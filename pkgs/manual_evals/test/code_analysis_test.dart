// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import 'analyzer_output.dart';

void main() {
  /// The analyzed directory: an absolute path in the platform's style.
  final directory = p.absolute('project');

  /// The absolute path of the file at [path] in the analyzed directory.
  String inDirectory(String path) => p.join(directory, path);

  group('CodeAnalysis', () {
    test('counts the diagnostics with each severity', () {
      final analysis = CodeAnalysis(
        directory: directory,
        diagnostics: [
          for (final severity in [
            DiagnosticSeverity.error,
            DiagnosticSeverity.info,
            DiagnosticSeverity.info,
          ])
            _diagnostic(severity),
        ],
      );

      expect(analysis.count(DiagnosticSeverity.error), 1);
      expect(analysis.count(DiagnosticSeverity.warning), 0);
      expect(analysis.count(DiagnosticSeverity.info), 2);
    });

    const error = DiagnosticSeverity.error;
    const warning = DiagnosticSeverity.warning;
    const info = DiagnosticSeverity.info;
    for (final (severities, grade, why) in [
      (<DiagnosticSeverity>[], CodeGrade.aPlus, 'no diagnostics'),
      ([info, info], CodeGrade.a, 'only infos'),
      ([warning], CodeGrade.b, 'one warning'),
      ([warning, warning, warning, info], CodeGrade.b, 'three warnings'),
      ([warning, warning, warning, warning], CodeGrade.c, 'four warnings'),
      ([error], CodeGrade.f, 'an error'),
      ([info, warning, error], CodeGrade.f, 'an error among other problems'),
    ]) {
      test('grades code with $why ${grade.label}', () {
        final analysis = CodeAnalysis(
          directory: directory,
          diagnostics: severities.map(_diagnostic),
        );

        expect(analysis.grade, grade);
      });
    }

    test('counts the diagnostics with each code, most frequent first', () {
      final analysis = CodeAnalysis(
        directory: directory,
        diagnostics: [
          for (final code in ['unused_import', 'dead_code', 'todo', 'todo'])
            _diagnostic(info, code: code),
        ],
      );

      expect(analysis.countsByCode.entries.map((e) => (e.key, e.value)), [
        ('todo', 2),
        ('dead_code', 1),
        ('unused_import', 1),
      ]);
    });

    test('counts the diagnostics in each file, the one with most first', () {
      final analysis = CodeAnalysis(
        directory: directory,
        diagnostics: [
          for (final path in ['b.dart', 'a.dart', 'c.dart', 'c.dart'])
            _diagnostic(info, path: path),
        ],
      );

      expect(analysis.countsByPath.entries.map((e) => (e.key, e.value)), [
        ('c.dart', 2),
        ('a.dart', 1),
        ('b.dart', 1),
      ]);
    });
  });

  test('CodeGrade labels run from A+ to F', () {
    expect(
      [for (final grade in CodeGrade.values) grade.label],
      ['A+', 'A', 'B', 'C', 'F'],
    );
  });

  group('parseAnalyzerOutput', () {
    List<Diagnostic> parse(List<Object?> diagnostics) => parseAnalyzerOutput(
      analyzerOutput(diagnostics),
      directory: directory,
    ).diagnostics;

    test('reads each diagnostic', () {
      final analysis = parseAnalyzerOutput(
        analyzerOutput([
          diagnostic(
            file: inDirectory('a.dart'),
            code: 'invalid_assignment',
            severity: 'ERROR',
            line: 3,
            column: 11,
            message: "A 'String' can't be assigned to an 'int'.",
            documentation: 'https://dart.dev/diagnostics/invalid_assignment',
          ),
          diagnostic(file: inDirectory('b.dart')),
        ]),
        directory: directory,
      );

      expect(analysis.directory, directory);
      expect(analysis.diagnostics, hasLength(2));
      final first = analysis.diagnostics.first;
      expect(first.severity, DiagnosticSeverity.error);
      expect(first.code, 'invalid_assignment');
      expect(first.path, 'a.dart');
      expect(first.line, 3);
      expect(first.column, 11);
      expect(first.message, "A 'String' can't be assigned to an 'int'.");
      expect(
        first.documentation,
        Uri.parse('https://dart.dev/diagnostics/invalid_assignment'),
      );
      expect(analysis.diagnostics.last.documentation, isNull);
    });

    test('reads output without diagnostics', () {
      expect(parse([]), isEmpty);
    });

    for (final (name, severity) in [
      ('ERROR', DiagnosticSeverity.error),
      ('WARNING', DiagnosticSeverity.warning),
      ('INFO', DiagnosticSeverity.info),
      ('SOMETHING_NEW', DiagnosticSeverity.info),
    ]) {
      test('reads the severity $name as ${severity.name}', () {
        final diagnostics = parse([
          diagnostic(file: inDirectory('a.dart'), severity: name),
        ]);

        expect(diagnostics.single.severity, severity);
      });
    }

    test('makes the paths of files in the directory relative to it', () {
      final outside = p.absolute('elsewhere', 'c.dart');

      final diagnostics = parse([
        diagnostic(file: inDirectory(p.join('lib', 'src', 'a.dart'))),
        diagnostic(file: outside),
      ]);

      expect(
        [for (final diagnostic in diagnostics) diagnostic.path],
        [p.join('lib', 'src', 'a.dart'), outside],
      );
    });

    for (final (output, why, message) in [
      ('Analyzing project...', 'is not JSON', "isn't JSON"),
      ('[]', 'is not an object', 'no list of diagnostics'),
      ('{"version": 2}', 'has no diagnostics', 'no list of diagnostics'),
      (
        analyzerOutput([
          {'code': 'unused_import', 'severity': 'WARNING'},
        ]),
        'has a diagnostic without a location',
        'unexpected format: {"code":"unused_import"',
      ),
      (
        analyzerOutput(['text']),
        'has a diagnostic that is not an object',
        '"text"',
      ),
    ]) {
      test('throws when the output $why', () {
        expect(
          () => parseAnalyzerOutput(output, directory: directory),
          throwsA(
            isA<CodeAnalysisException>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      });
    }
  });

  group('analyzeCode', () {
    /// A process runner that records how it was run, and reports [result].
    ProcessRunner runnerReporting(
      ProcessResult result, {
      List<String>? ranWith,
    }) => (executable, arguments) async {
      ranWith?.addAll([executable, ...arguments]);
      return result;
    };

    test('runs dart analyze on the directory and reads its output', () async {
      // The analyzer reports paths with symbolic links resolved.
      final sandbox = Directory(d.sandbox).resolveSymbolicLinksSync();
      final ranWith = <String>[];

      final analysis = await analyzeCode(
        d.sandbox,
        runProcess: runnerReporting(
          // The analyzer exits with a code other than 0 when it finds
          // problems.
          ProcessResult(
            0,
            3,
            analyzerOutput([diagnostic(file: p.join(sandbox, 'a.dart'))]),
            '',
          ),
          ranWith: ranWith,
        ),
      );

      expect(p.basenameWithoutExtension(ranWith.first), 'dart');
      expect(ranWith.skip(1), ['analyze', '--format=json', sandbox]);
      expect(analysis.directory, sandbox);
      expect(analysis.diagnostics.single.path, 'a.dart');
    });

    test('throws with the reason when the analyzer reports nothing', () {
      expect(
        analyzeCode(
          'missing',
          runProcess: runnerReporting(
            ProcessResult(
              0,
              64,
              '',
              "\nDirectory or file doesn't exist: missing\n"
                  '\n'
                  'Usage: dart analyze',
            ),
          ),
        ),
        throwsA(
          isA<CodeAnalysisException>().having(
            (e) => e.message,
            'message',
            'The Dart analyzer reported no results (exit code 64): '
                "Directory or file doesn't exist: missing",
          ),
        ),
      );
    });

    test('throws when the analyzer cannot be run', () {
      expect(
        analyzeCode(
          'project',
          runProcess: (executable, arguments) =>
              throw ProcessException(executable, arguments, 'No such file'),
        ),
        throwsA(
          isA<CodeAnalysisException>().having(
            (e) => '$e',
            'toString()',
            "Can't run the Dart analyzer: No such file",
          ),
        ),
      );
    });

    // This runs the real analyzer, so it fails if the format of its output
    // changes. The file name isn't ASCII, to check how the output is decoded.
    test('reads what the Dart analyzer reports', () async {
      await d.dir('project', [
        d.file('pubspec.yaml', 'name: project\nenvironment:\n  sdk: ^3.0.0\n'),
        // Don't use the options of a directory above the sandbox.
        d.file('analysis_options.yaml', ''),
        d.dir('lib', [
          d.file(
            'café.dart',
            'void main() {\n'
                '  var unused = 1;\n'
                '  int count = "one";\n'
                '  print(count);\n'
                '}\n',
          ),
        ]),
      ]).create();

      final analysis = await analyzeCode(d.path('project'));

      expect(
        [
          for (final diagnostic in analysis.diagnostics)
            (
              diagnostic.severity,
              diagnostic.code,
              diagnostic.path,
              diagnostic.line,
              diagnostic.documentation?.host,
            ),
        ],
        unorderedEquals([
          (
            DiagnosticSeverity.error,
            'invalid_assignment',
            p.join('lib', 'café.dart'),
            3,
            'dart.dev',
          ),
          (
            DiagnosticSeverity.warning,
            'unused_local_variable',
            p.join('lib', 'café.dart'),
            2,
            'dart.dev',
          ),
        ]),
      );
    });
  });
}

/// A diagnostic with [severity] and [code], in the file at [path].
Diagnostic _diagnostic(
  DiagnosticSeverity severity, {
  String code = 'some_code',
  String path = 'a.dart',
}) => Diagnostic(
  severity: severity,
  code: code,
  path: path,
  line: 1,
  column: 1,
  message: 'A problem.',
);
