// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// How serious a [Diagnostic] is.
///
/// The severities are in order, with the most serious first.
enum DiagnosticSeverity {
  /// The code is invalid, for example because it doesn't compile.
  error,

  /// The code is valid, but is probably a mistake.
  warning,

  /// A suggestion, such as a lint.
  info,
}

/// A problem that the Dart analyzer reported in a file.
final class const Diagnostic({
  /// How serious the problem is.
  required final DiagnosticSeverity severity,

  /// The analyzer's code for the problem, such as `unused_local_variable`.
  required final String code,

  /// The path of the file with the problem, relative to the analyzed
  /// directory if the file is in it.
  required final String path,

  /// The line the problem starts on, counting from 1.
  required final int line,

  /// The column the problem starts at, counting from 1.
  required final int column,

  /// The analyzer's description of the problem.
  required final String message,

  /// The page that documents [code], if it has one.
  final Uri? documentation,
});

/// The problems that the Dart analyzer reported in the code in a directory.
final class CodeAnalysis({
  /// The directory that was analyzed, as an absolute path.
  required final String directory,
  required Iterable<Diagnostic> diagnostics,
}) {
  /// The problems, in the order the analyzer reported them.
  final List<Diagnostic> diagnostics = List.unmodifiable(diagnostics);

  /// The number of [diagnostics] with [severity].
  int count(DiagnosticSeverity severity) =>
      diagnostics.where((diagnostic) => diagnostic.severity == severity).length;

  /// The grade for the code, which depends on the most serious problems in
  /// it (see [CodeGrade]).
  CodeGrade get grade => switch ((
    errors: count(DiagnosticSeverity.error),
    warnings: count(DiagnosticSeverity.warning),
    total: diagnostics.length,
  )) {
    (errors: > 0, warnings: _, total: _) => CodeGrade.f,
    (errors: _, warnings: > _maxWarningsForB, total: _) => CodeGrade.c,
    (errors: _, warnings: > 0, total: _) => CodeGrade.b,
    (errors: _, warnings: _, total: > 0) => CodeGrade.a,
    _ => CodeGrade.aPlus,
  };

  /// The number of [diagnostics] with each [Diagnostic.code], most frequent
  /// first, then in order of the codes.
  late final Map<String, int> countsByCode = _counts(
    diagnostics.map((diagnostic) => diagnostic.code),
  );

  /// The number of [diagnostics] in each file, by its [Diagnostic.path], the
  /// file with the most first, then in order of the paths.
  late final Map<String, int> countsByPath = _counts(
    diagnostics.map((diagnostic) => diagnostic.path),
  );
}

/// A grade for the quality of analyzed code.
enum CodeGrade {
  /// The analyzer reported no problems.
  aPlus('A+'),

  /// The analyzer reported only suggestions, such as lints.
  a('A'),

  /// The analyzer reported one to [_maxWarningsForB] warnings, and no errors.
  b('B'),

  /// The analyzer reported more than [_maxWarningsForB] warnings, and no
  /// errors.
  c('C'),

  /// The analyzer reported at least one error.
  f('F');

  const CodeGrade(this.label);

  /// The grade the way it's written, such as `A+`.
  final String label;
}

/// The most warnings that code can have and still get a [CodeGrade.b].
const _maxWarningsForB = 3;

/// Returns how many times each of [keys] occurs, as an unmodifiable map with
/// the most frequent key first, then in order of the keys.
Map<String, int> _counts(Iterable<String> keys) {
  final counts = <String, int>{};
  for (final key in keys) {
    counts.update(key, (count) => count + 1, ifAbsent: () => 1);
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return Map.unmodifiable(Map.fromEntries(entries));
}

/// Thrown when the Dart analyzer can't be run, or its output isn't
/// understood.
final class CodeAnalysisException(
  /// What went wrong.
  final String message,
) implements Exception {
  @override
  String toString() => message;
}

/// Runs [executable] with [arguments] and returns its result, the way
/// `Process.run` does.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Analyzes the Dart code in [directory] with `dart analyze`.
///
/// The analyzer is run with [runProcess], which defaults to starting a
/// process. It's the analyzer of the Dart SDK that is running this program,
/// if that can be found, and otherwise the `dart` on the path.
///
/// Throws a [CodeAnalysisException] if [directory] isn't a directory or has
/// no Dart files to analyze, if the analyzer can't be run or reports no
/// results, or if its results aren't understood.
Future<CodeAnalysis> analyzeCode(
  String directory, {
  ProcessRunner? runProcess,
}) async {
  // The analyzer reports the canonical paths of files, so analyze the
  // canonical path of the directory, to tell which files are in it.
  final canonicalDirectory = _canonicalPath(directory);
  if (!Directory(canonicalDirectory).existsSync()) {
    throw CodeAnalysisException('Directory not found: $canonicalDirectory');
  }
  // The analyzer reports no problems in a directory without code, which
  // would make it look like the best code there can be.
  if (!await _hasDartFiles(canonicalDirectory)) {
    throw CodeAnalysisException('No Dart files in $canonicalDirectory');
  }

  final ProcessResult result;
  try {
    result = await (runProcess ?? _runProcess)(_dartExecutable, [
      'analyze',
      '--format=json',
      canonicalDirectory,
    ]);
  } on ProcessException catch (e) {
    throw CodeAnalysisException("Can't run the Dart analyzer: ${e.message}");
  }

  // The analyzer's exit code says whether it found problems, not whether it
  // ran, so tell that from its output.
  final output = '${result.stdout}';
  if (output.trim().isEmpty) {
    final reason = LineSplitter.split('${result.stderr}')
        .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
    throw CodeAnalysisException(
      'The Dart analyzer reported no results (exit code ${result.exitCode})'
      '${reason.isEmpty ? '.' : ': $reason'}',
    );
  }
  return parseAnalyzerOutput(output, directory: canonicalDirectory);
}

/// Reads the [output] of `dart analyze --format=json`.
///
/// The files in [directory] get paths relative to it. The analyzer reports
/// absolute paths with symbolic links resolved, so [directory] must be one
/// too.
///
/// Throws a [CodeAnalysisException] if [output] isn't understood. A
/// diagnostic in an unexpected format isn't skipped, because leaving out
/// problems would make code look better than it is.
CodeAnalysis parseAnalyzerOutput(String output, {required String directory}) {
  final Object? json;
  try {
    json = jsonDecode(output);
  } on FormatException catch (e) {
    throw CodeAnalysisException(
      "The Dart analyzer's output isn't JSON: ${e.message}",
    );
  }
  if (json case {'diagnostics': final List<Object?> diagnostics}) {
    return CodeAnalysis(
      directory: directory,
      diagnostics: [
        for (final diagnostic in diagnostics)
          _parseDiagnostic(diagnostic, directory),
      ],
    );
  }
  throw CodeAnalysisException(
    "The Dart analyzer's output has no list of diagnostics.",
  );
}

Diagnostic _parseDiagnostic(Object? json, String directory) => switch (json) {
  {
    'code': final String code,
    'severity': final String severity,
    'problemMessage': final String message,
    'location': {
      'file': final String file,
      'range': {'start': {'line': final int line, 'column': final int column}},
    },
  } =>
    Diagnostic(
      // Any other severity is one this package doesn't know, so it can't be
      // one of the two that lower a grade.
      severity: _severities[severity] ?? DiagnosticSeverity.info,
      code: code,
      path: p.isWithin(directory, file)
          ? p.relative(file, from: directory)
          : file,
      line: line,
      column: column,
      message: message,
      documentation: switch (json['documentation']) {
        final String url => Uri.tryParse(url),
        _ => null,
      },
    ),
  _ => throw CodeAnalysisException(
    'The Dart analyzer reported a diagnostic in an unexpected format: '
    '${jsonEncode(json)}',
  ),
};

/// The analyzer's names for the severities.
const _severities = {
  'ERROR': DiagnosticSeverity.error,
  'WARNING': DiagnosticSeverity.warning,
  'INFO': DiagnosticSeverity.info,
};

/// Whether [directory] has a Dart file that the analyzer analyzes.
///
/// Like the analyzer, this follows links, and skips files and directories
/// whose names start with a dot, such as `.dart_tool`.
Future<bool> _hasDartFiles(String directory) async {
  // The directories that were listed, by their paths with links resolved, so
  // that links that loop aren't followed forever.
  final listed = <String>{};
  final toList = [Directory(directory)];
  try {
    while (toList.isNotEmpty) {
      final next = toList.removeLast();
      if (!listed.add(await next.resolveSymbolicLinks())) continue;
      await for (final entity in next.list()) {
        if (p.basename(entity.path).startsWith('.')) continue;
        if (entity is Directory) {
          toList.add(entity);
        } else if (entity is File && p.extension(entity.path) == '.dart') {
          return true;
        }
      }
    }
    return false;
  } on FileSystemException catch (e) {
    throw CodeAnalysisException("Can't read $directory: ${e.message}");
  }
}

/// Returns [path] as an absolute path with symbolic links resolved, or just
/// as an absolute path if it doesn't exist.
String _canonicalPath(String path) {
  try {
    return Directory(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return p.canonicalize(path);
  }
}

/// The `dart` executable of the SDK that is running this program, or the
/// `dart` on the path if it can't be found.
///
/// [Platform.resolvedExecutable] isn't `dart` when this program has been
/// compiled, but the SDK's `dart` is beside the runtime that runs it.
String get _dartExecutable {
  final dart = p.join(
    p.dirname(Platform.resolvedExecutable),
    Platform.isWindows ? 'dart.exe' : 'dart',
  );
  return File(dart).existsSync() ? dart : 'dart';
}

/// Runs a process, reading its output as UTF-8, which is what the analyzer
/// writes even where it isn't the system encoding, as on Windows.
Future<ProcessResult> _runProcess(String executable, List<String> arguments) =>
    Process.run(
      executable,
      arguments,
      stdoutEncoding: _utf8,
      stderrEncoding: _utf8,
    );

const _utf8 = Utf8Codec(allowMalformed: true);
