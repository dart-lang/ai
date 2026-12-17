// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

/// What `agentapi get-conversation-metadata` prints for a conversation that
/// the user started.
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

/// A process runner that reports that the process exited with [exitCode]
/// after writing [stdout] and [stderr].
ProcessRunner _runnerReporting({
  int exitCode = 0,
  String stdout = '',
  String stderr = '',
}) =>
    (executable, arguments) async => ProcessResult(0, exitCode, stdout, stderr);

Matcher _isUnknown(Object? reason) =>
    isA<Unknown>().having((unknown) => unknown.reason, 'reason', reason);

void main() {
  test('detects the current conversation from the environment', () {
    String? current(Map<String, String> environment) =>
        AntigravityEnvironmentSource(environment: environment)
            .currentConversationId;

    expect(
      current({
        AntigravityTranscriptSource.conversationIdEnvironmentVariable: ' id ',
      }),
      'id',
    );
    expect(current({}), isNull);
  });

  test('asks the runtime for the metadata of the conversation', () async {
    final ranWith = <String>[];
    final source = AntigravityEnvironmentSource(
      runProcess: (executable, arguments) async {
        ranWith.addAll([executable, ...arguments]);
        // The tool logs to stderr even when it succeeds.
        return ProcessResult(0, 0, _metadataOutput, 'I1209 Channel created');
      },
    );

    final environment = await source.loadEnvironment('top');

    expect(ranWith, ['agentapi', 'get-conversation-metadata', 'top']);
    expect(environment.conversationId, 'top');
    expect(
      environment.identity,
      isA<Known<ConversationIdentity>>().having(
        (known) => known.value.rootId,
        'rootId',
        'top',
      ),
    );
    expect(
      environment.workspacePaths,
      isA<Known<List<String>>>().having((known) => known.value, 'value', [
        'vscode-remote://host/repo',
      ]),
    );
    // The runtime doesn't report the tools or the isolation of a
    // conversation that the user started.
    expect(environment.tools, isA<Unknown>());
    expect(environment.inheritedCustomizations, isA<Unknown>());
  });

  test("loads the tools and isolation of a subagent's agent", () async {
    final source = AntigravityEnvironmentSource(
      runProcess: _runnerReporting(
        stdout: jsonEncode({
          'response': {
            'conversationMetadata': {
              'metadata': {
                'rootConversationId': 'top',
                'parentConversationId': 'top',
                'staticConfig': {
                  'agentConfig': {
                    'mixinConfig': {
                      'tools': [
                        {'name': 'read_file'},
                      ],
                    },
                    'customizationDiscovery': {
                      'mcp': {'inheritUser': false},
                    },
                  },
                },
              },
            },
          },
        }),
      ),
    );

    final environment = await source.loadEnvironment('subagent');

    expect(
      environment.tools,
      isA<Known<List<String>>>().having((known) => known.value, 'value', [
        'read_file',
      ]),
    );
    expect(
      environment.inheritedCustomizations,
      isA<Known<Map<CustomizationKind, Set<CustomizationScope>>>>()
          .having(
            (known) => known.value[CustomizationKind.mcpServers],
            'MCP servers',
            isEmpty,
          )
          .having(
            (known) => known.value[CustomizationKind.skills],
            'skills',
            CustomizationScope.values,
          ),
    );
  });

  test('knows only the parts that the metadata has', () async {
    final source = AntigravityEnvironmentSource(
      runProcess: _runnerReporting(
        stdout: jsonEncode({
          'response': {
            'conversationMetadata': {
              'metadata': {'rootConversationId': 'top'},
            },
          },
        }),
      ),
    );

    final environment = await source.loadEnvironment('top');

    expect(environment.identity, isA<Known<ConversationIdentity>>());
    expect(
      environment.workspacePaths,
      _isUnknown('the metadata has no list of `workspaceUris`'),
    );
  });

  group('knows nothing, and says why, when', () {
    Future<void> expectAllUnknown(
      ProcessRunner runProcess,
      String reason,
    ) async {
      final environment = await AntigravityEnvironmentSource(
        runProcess: runProcess,
      ).loadEnvironment('missing');

      expect(environment.conversationId, 'missing');
      expect(environment.identity, _isUnknown(reason));
      expect(environment.workspacePaths, _isUnknown(reason));
      expect(environment.tools, _isUnknown(reason));
      expect(environment.inheritedCustomizations, _isUnknown(reason));
    }

    test('the runtime reports an error', () async {
      await expectAllUnknown(
        _runnerReporting(
          exitCode: 1,
          stdout: jsonEncode({
            'response': <String, Object?>{},
            'error': 'rpc error: code = NotFound',
          }),
        ),
        'the runtime reported an error: rpc error: code = NotFound',
      );
    });

    test('agentapi cannot be run', () async {
      await expectAllUnknown(
        (executable, arguments) => throw ProcessException(
          executable,
          arguments,
          'No such file or directory',
          2,
        ),
        "can't run `agentapi`: No such file or directory",
      );
    });

    test('agentapi prints nothing', () async {
      await expectAllUnknown(
        _runnerReporting(exitCode: 2, stdout: '\n', stderr: 'Usage: agentapi'),
        '`agentapi get-conversation-metadata` printed nothing (exit code 2)',
      );
    });

    test('the output of agentapi is not understood', () async {
      await expectAllUnknown(
        _runnerReporting(stdout: 'Usage: agentapi'),
        "the runtime's response isn't JSON",
      );
    });
  });
}
