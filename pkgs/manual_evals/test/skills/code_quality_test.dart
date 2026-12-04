// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../../skills/manual-evals-code-quality/scripts/code_quality.dart'
    as code_quality;
import '../analyzer_output.dart';
import '../scripts.dart';

void main() {
  /// Runs the script in this process. The Dart analyzer is run with
  /// [runProcess], or for real if it isn't given.
  Future<ScriptResult> run(List<String> args, {ProcessRunner? runProcess}) =>
      captureOutput(
        (out, err) =>
            code_quality.run(args, runProcess: runProcess, out: out, err: err),
      );

  /// Creates a directory with the Dart file `a.dart`, holding [code], in the
  /// sandbox, and returns its path.
  Future<String> createProject({String code = ''}) async {
    await d.dir('project', [
      // Don't use the options of a directory above the sandbox.
      d.file('analysis_options.yaml', ''),
      d.file('a.dart', code),
    ]).create();
    return d.path('project');
  }

  test('prints a report on the code in a directory', () async {
    final project = await createProject();
    // The analyzer reports paths with symbolic links resolved.
    final file = p.join(
      Directory(project).resolveSymbolicLinksSync(),
      'a.dart',
    );

    final result = await run(
      [project],
      runProcess: (_, _) async =>
          ProcessResult(0, 3, analyzerOutput([diagnostic(file: file)]), ''),
    );

    expect(result.exitCode, 0, reason: result.stderr);
    expect(result.stdout, contains('Grade: **B**'));
    expect(result.stdout, contains('`a.dart:1:1` warning'));
    expect(result.stderr, isEmpty);
  });

  test('grades code with the Dart analyzer', () async {
    final project = await createProject(code: 'void main() {}\n');

    final result = await run([project]);

    expect(result.exitCode, 0, reason: result.stderr);
    expect(result.stdout, contains('Grade: **A+**'));
  });

  test('fails with the reason when the code cannot be analyzed', () async {
    final result = await run([d.path('missing')]);

    expect(result.exitCode, 1, reason: result.stdout);
    expect(result.stderr, startsWith('Directory not found: '));
    expect(result.stdout, isEmpty);
  });

  test('prints usage for --help', () async {
    final result = await run(['--help']);

    expect(result.exitCode, 0);
    expect(result.stdout, contains('Usage:'));
  });

  test('rejects invalid arguments', () async {
    for (final args in [
      <String>[],
      ['a', 'b'],
      ['--verbose', 'a'],
    ]) {
      final result = await run(args);

      expect(result.exitCode, 64, reason: '$args');
      expect(result.stderr, contains('Usage:'), reason: '$args');
    }
  });
}
