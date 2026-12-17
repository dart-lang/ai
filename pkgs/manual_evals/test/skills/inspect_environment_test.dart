// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

import '../../skills/manual-evals-inspect-environment/scripts/inspect_environment.dart'
    as inspect_environment;
import '../scripts.dart';

/// What the runtime's tool prints for a conversation that the user started.
final _metadataOutput = jsonEncode({
  'response': {
    'conversationMetadata': {
      'metadata': {
        'rootConversationId': 'top',
        'workspaceUris': ['vscode-remote://host/repo'],
      },
    },
  },
});

void main() {
  /// The commands that the script ran, each as its executable and arguments.
  late List<List<String>> commands;
  setUp(() => commands = []);

  /// Runs the script in this process, in the process environment
  /// [environment]. The runtime's tool prints [agentapiOutput], and there is
  /// no `flutter` to run.
  Future<ScriptResult> run(
    List<String> args, {
    Map<String, String> environment = const {},
    String? agentapiOutput,
  }) => captureOutput(
    (out, err) => inspect_environment.run(
      args,
      environment: environment,
      runProcess: (executable, arguments) async {
        commands.add([executable, ...arguments]);
        return switch (executable) {
          'agentapi' => ProcessResult(
            0,
            0,
            agentapiOutput ?? _metadataOutput,
            '',
          ),
          _ => throw ProcessException(executable, arguments, 'Not found', 2),
        };
      },
      out: out,
      err: err,
    ),
  );

  test('prints a report on the environment of a conversation', () async {
    final result = await run(['top']);

    expect(result.exitCode, 0, reason: result.stderr);
    expect(commands.first, ['agentapi', 'get-conversation-metadata', 'top']);
    expect(
      result.stdout,
      allOf(
        startsWith('# Environment of conversation `top`\n'),
        contains('- Started by: the user\n'),
        contains('- Workspaces: `vscode-remote://host/repo`\n'),
        contains('- Dart: ${Platform.version.split(' ').first} at '),
        contains('- Flutter: none on the path (observed now)\n'),
      ),
    );
    expect(result.stderr, isEmpty);
  });

  test('reports on the current conversation when none is given', () async {
    final result = await run(
      [],
      environment: {
        AntigravityTranscriptSource.conversationIdEnvironmentVariable: 'now',
      },
    );

    expect(result.exitCode, 0, reason: result.stderr);
    expect(commands.first.last, 'now');
    expect(result.stdout, startsWith('# Environment of conversation `now`\n'));
  });

  test('reports what is unknown, and why', () async {
    final result = await run(['top']);

    expect(result.exitCode, 0, reason: result.stderr);
    expect(
      result.stdout,
      contains(
        "- Tools: unknown (the runtime didn't report the agent's "
        'configuration)\n',
      ),
    );
  });

  test('fails with the reason when nothing is known', () async {
    final result = await run([
      'missing',
    ], agentapiOutput: '{"response": {}, "error": "not found"}');

    expect(result, (
      exitCode: 1,
      stdout: '',
      stderr:
          'Nothing is known about the environment of conversation missing: '
          'the runtime reported an error: not found\n',
    ));
    // There is nothing to report with the SDKs, so they aren't looked for.
    expect(commands, hasLength(1));
  });

  test('fails when there is no conversation to report on', () async {
    final result = await run([]);

    expect(result.exitCode, 64);
    expect(result.stderr, startsWith('No conversation ID given'));
    expect(result.stdout, isEmpty);
    expect(commands, isEmpty);
  });

  test('prints usage for --help', () async {
    final result = await run(['--help']);

    expect(result.exitCode, 0);
    expect(result.stdout, contains('Usage:'));
    expect(commands, isEmpty);
  });

  test('rejects invalid arguments', () async {
    for (final args in [
      ['a', 'b'],
      ['--verbose'],
    ]) {
      final result = await run(args);

      expect(result.exitCode, 64, reason: '$args');
      expect(result.stderr, contains('Usage:'), reason: '$args');
    }
  });
}
