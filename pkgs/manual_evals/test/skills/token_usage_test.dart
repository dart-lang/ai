// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../../skills/manual-evals-token-usage/scripts/token_usage.dart'
    as token_usage;
import '../scripts.dart';

void main() {
  Future<ScriptResult> run(List<String> args) =>
      runScript(token_usage.run, args);

  test('prints a report', () async {
    await d.dir('conv', [
      d.dir('.system_generated', [
        d.dir('logs', [
          d.file(
            'transcript_full.jsonl',
            jsonEncode({
              'step_index': 0,
              'type': 'PLANNER_RESPONSE',
              'source': 'MODEL',
              'input_tokens': 1200,
              'cache_read_tokens': 0,
              'output_tokens': 34,
            }),
          ),
        ]),
      ]),
    ]).create();

    final result = await run(['conv']);

    expect(result.exitCode, 0, reason: result.stderr);
    expect(result.stdout, startsWith('# Token usage\n'));
    expect(result.stdout, contains('| `conv` (root) | 1 | 1,200 | 0 | 34 |'));
  });

  test('prints usage for --help', () async {
    final result = await run(['--help']);

    expect(result.exitCode, 0);
    expect(result.stdout, contains('Usage:'));
  });

  test('fails cleanly when the transcript is missing', () async {
    final result = await run(['missing']);

    expect(result.exitCode, 1);
    expect(result.stderr, contains('Transcript not found'));
  });

  test('rejects unknown arguments', () async {
    for (final args in [
      ['--verbose'],
      ['a', 'b'],
    ]) {
      final result = await run(args);

      expect(result.exitCode, 64, reason: '$args');
      expect(result.stderr, contains('Usage:'), reason: '$args');
    }
  });
}
