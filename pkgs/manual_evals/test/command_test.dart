// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:args/args.dart';
import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import 'analyzer_output.dart';
import 'scripts.dart';

void main() {
  group('runCodeAnalysisCommand', () {
    /// What the command's `report` was called with, if it was.
    (CodeAnalysis, ArgResults)? reported;
    setUp(() => reported = null);

    /// Runs a command with a `--loud` flag, whose `report` returns 7. The
    /// analyzer reports no problems.
    Future<ScriptResult> run(List<String> args) => captureOutput(
      (out, err) => runCodeAnalysisCommand(
        args,
        usage: 'Usage: grade [options] <directory>',
        parser: ArgParser()..addFlag('loud', help: 'Make more noise.'),
        runProcess: (_, _) async => ProcessResult(0, 0, analyzerOutput([]), ''),
        out: out,
        err: err,
        report: (analysis, options, out) {
          reported = (analysis, options);
          out.writeln('Reported.');
          return 7;
        },
      ),
    );

    /// Creates a directory with a Dart file in the sandbox, and returns its
    /// path.
    Future<String> createProject() async {
      await d.dir('project', [d.file('a.dart', '')]).create();
      return d.path('project');
    }

    test('reports on the analysis of the directory', () async {
      final project = await createProject();

      final result = await run(['--loud', project]);

      expect(result, (exitCode: 7, stdout: 'Reported.\n', stderr: ''));
      final (analysis, options) = reported!;
      expect(analysis.directory, Directory(project).resolveSymbolicLinksSync());
      expect(options.flag('loud'), isTrue);
    });

    test('takes a directory after --', () async {
      await d.dir('-project', [d.file('a.dart', '')]).create();

      final result = await run(['--', d.path('-project')]);

      expect(result.exitCode, 7, reason: result.stderr);
    });

    test('prints the usage, with help for each option, for --help', () async {
      for (final args in [
        ['--help'],
        ['somewhere', '-h'],
      ]) {
        final result = await run(args);

        expect(result.exitCode, 0, reason: '$args');
        expect(
          result.stdout,
          allOf(
            startsWith('Usage: grade [options] <directory>\n'),
            contains('--[no-]loud'),
            contains('Make more noise.'),
            contains('--help'),
          ),
          reason: '$args',
        );
        expect(reported, isNull, reason: '$args');
      }
    });

    test('rejects invalid arguments, saying why', () async {
      for (final (args, why) in [
        (<String>[], 'No directory given.'),
        (['a', 'b'], 'Expected one directory: [a, b]'),
        (['--quiet', 'a'], '--quiet'),
      ]) {
        final result = await run(args);

        expect(result.exitCode, 64, reason: '$args');
        expect(result.stderr, contains(why), reason: '$args');
        expect(result.stderr, contains('Usage: grade'), reason: '$args');
        expect(result.stdout, isEmpty, reason: '$args');
        expect(reported, isNull, reason: '$args');
      }
    });

    test('fails with the reason when the code cannot be analyzed', () async {
      await d.dir('empty').create();

      final result = await run([d.path('empty')]);

      expect(result.exitCode, 1, reason: result.stdout);
      expect(result.stderr, startsWith('No Dart files in '));
      expect(result.stdout, isEmpty);
      expect(reported, isNull);
    });
  });
}
