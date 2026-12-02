// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:manual_evals/src/transcript.dart' show splitTurns;
import 'package:test/test.dart';

import 'steps.dart';

void main() {
  group('TranscriptStep', () {
    test('exposes every recorded field', () {
      final step = TranscriptStep({
        'step_index': 7,
        'source': 'MODEL',
        'type': 'PLANNER_RESPONSE',
        'status': 'DONE',
        'exit_code': 2,
        'error': 'boom',
        'error_code': 13,
        'created_at': '2026-10-29T23:10:48Z',
        'input_tokens': 1027,
        'cache_read_tokens': 140786,
        'output_tokens': 387,
        'content': 'c',
        'thinking': 't',
        'tool_calls': [
          {'name': 'run_command', 'args': <String, Object?>{}},
          'malformed',
          {'name': 42},
        ],
        'truncated_fields': ['content', 7],
      });

      expect(step.stepIndex, 7);
      expect(step.source, StepSource.model);
      expect(step.type, StepType.plannerResponse);
      expect(step.status, StepStatus.done);
      expect(step.exitCode, 2);
      expect(step.error, 'boom');
      expect(step.errorCode, '13');
      expect(step.createdAt, DateTime.utc(2026, 10, 29, 23, 10, 48));
      expect(step.inputTokens, 1027);
      expect(step.cacheReadTokens, 140786);
      expect(step.outputTokens, 387);
      expect(step.recordsTokenUsage, isTrue);
      expect(step.content, 'c');
      expect(step.thinking, 't');
      expect(step.toolCalls, hasLength(3));
      expect(step.toolCallNames, ['run_command', null, null]);
      expect(step.truncatedFields, ['content']);
    });

    test('returns defaults for missing fields', () {
      final step = TranscriptStep({});

      expect(step.stepIndex, isNull);
      expect(step.source, const StepSource(''));
      expect(step.type, const StepType(''));
      expect(step.status, const StepStatus(''));
      expect(step.exitCode, isNull);
      expect(step.error, isNull);
      expect(step.errorCode, isNull);
      expect(step.createdAt, isNull);
      expect(step.inputTokens, isNull);
      expect(step.cacheReadTokens, isNull);
      expect(step.outputTokens, isNull);
      expect(step.recordsTokenUsage, isFalse);
      expect(step.content, '');
      expect(step.thinking, '');
      expect(step.toolCalls, isNull);
      expect(step.toolCallNames, isEmpty);
      expect(step.truncatedFields, isEmpty);
    });

    test('returns defaults for fields of the wrong type', () {
      final step = TranscriptStep({
        'step_index': '7',
        'source': 1,
        'type': 5,
        'status': true,
        'exit_code': '2',
        'error': ['boom'],
        'error_code': {'code': 13},
        'created_at': 20261029,
        'input_tokens': '1027',
        'cache_read_tokens': null,
        'output_tokens': <Object?>[],
        'content': <String, Object?>{},
        'thinking': 3.5,
        'tool_calls': {'name': 'run_command'},
        'truncated_fields': 'content',
      });

      expect(step.stepIndex, isNull);
      expect(step.source, const StepSource(''));
      expect(step.type, const StepType(''));
      expect(step.status, const StepStatus(''));
      expect(step.exitCode, isNull);
      expect(step.error, isNull);
      expect(step.errorCode, isNull);
      expect(step.createdAt, isNull);
      expect(step.inputTokens, isNull);
      expect(step.cacheReadTokens, isNull);
      expect(step.outputTokens, isNull);
      expect(step.recordsTokenUsage, isFalse);
      expect(step.content, '');
      expect(step.thinking, '');
      expect(step.toolCalls, isNull);
      expect(step.toolCallNames, isEmpty);
      expect(step.truncatedFields, isEmpty);
    });

    test('keeps unknown types, sources, and statuses', () {
      final step = TranscriptStep({
        'type': 'FUTURE_TYPE',
        'source': 'FUTURE_SOURCE',
        'status': 'FUTURE_STATUS',
      });

      expect(step.type.name, 'FUTURE_TYPE');
      expect(step.source.name, 'FUTURE_SOURCE');
      expect(step.status.name, 'FUTURE_STATUS');
      expect(switch (step.type) {
        StepType.plannerResponse => 'model call',
        StepType(:final name) => 'other: $name',
      }, 'other: FUTURE_TYPE');
    });

    test('reads the user request on one line', () {
      String request(String content) =>
          TranscriptStep({'type': 'USER_INPUT', 'content': content})
              .userRequest;

      expect(
        request(
          '<USER_REQUEST>\n  Hello\n\n world  \n</USER_REQUEST>\n'
          '<ADDITIONAL_METADATA>\nThe user is: someone.\n'
          '</ADDITIONAL_METADATA>',
        ),
        'Hello world',
      );
      expect(
        request(
          'The user left comments.\n<USER_REQUEST>\n</USER_REQUEST>\n'
          '<ADDITIONAL_METADATA>\nThe user is: someone.\n'
          '</ADDITIONAL_METADATA>',
        ),
        'The user left comments.',
      );
      expect(request('No tags'), 'No tags');
    });

    test('reads the items triggered outside the user request', () {
      final step = TranscriptStep({
        'type': 'USER_INPUT',
        'content':
            '/plan is a [Slash Command]:\n'
            'review is a [Skill]:\n'
            '<USER_REQUEST>\nfoo is a [bar]: not a trigger\n</USER_REQUEST>',
      });

      expect(step.triggeredItems, [
        (name: '/plan', kind: 'Slash Command'),
        (name: 'review', kind: 'Skill'),
      ]);
      expect(TranscriptStep({}).triggeredItems, isEmpty);
    });

    test('is a tool result only for MODEL steps that are not messages or '
        'planner responses', () {
      bool isToolResult(String source, String type) =>
          TranscriptStep({'source': source, 'type': type}).isToolResult;

      expect(isToolResult('MODEL', 'GENERIC'), isTrue);
      expect(isToolResult('MODEL', 'RUN_COMMAND'), isTrue);
      expect(isToolResult('MODEL', 'SOME_FUTURE_TOOL'), isTrue);
      expect(isToolResult('MODEL', 'PLANNER_RESPONSE'), isFalse);
      expect(isToolResult('MODEL', 'EPHEMERAL_MESSAGE'), isFalse);
      expect(isToolResult('SYSTEM', 'SYSTEM_MESSAGE'), isFalse);
      expect(isToolResult('SYSTEM', 'ERROR_MESSAGE'), isFalse);
      expect(isToolResult('MODEL', 'ERROR_MESSAGE'), isFalse);
      expect(isToolResult('USER_EXPLICIT', 'USER_INPUT'), isFalse);
    });
  });

  group('pairToolResults', () {
    List<(String?, String)> pairs(List<Map<String, Object?>> steps) => [
      for (final (:toolName, :step) in pairToolResults(transcript(steps).steps))
        (toolName, step.content),
    ];

    test('pairs results with calls in order', () {
      expect(
        pairs([
          modelCall(calls: [toolCall('read_file'), toolCall('run_command')]),
          toolResult('file'),
          systemMessage('Note'),
          {...toolResult('command'), 'type': 'RUN_COMMAND'},
          toolResult('extra'),
          modelCall(calls: [toolCall('search_web')]),
          toolResult('web'),
        ]),
        [
          ('read_file', 'file'),
          ('run_command', 'command'),
          ('search_web', 'web'),
        ],
      );
    });

    test('skips calls answered by an error message from any source', () {
      expect(
        pairs([
          modelCall(
            calls: [
              toolCall('bad_call'),
              toolCall('bad_call'),
              toolCall('run_command'),
            ],
          ),
          errorMessage(),
          {...errorMessage(), 'source': 'MODEL'},
          toolResult('command'),
        ]),
        [('run_command', 'command')],
      );
    });

    test('drops pending calls at the next planner response', () {
      expect(
        pairs([
          modelCall(calls: [toolCall('run_command')]),
          modelCall(),
          toolResult('orphan'),
        ]),
        isEmpty,
      );
    });

    test('pairs malformed calls with a null tool name', () {
      expect(
        pairs([
          modelCall(calls: ['malformed']),
          toolResult('output'),
        ]),
        [(null, 'output')],
      );
    });
  });

  group('pairToolCalls', () {
    /// The calls in [steps] as (model call step index, tool name, answer
    /// content or `null`).
    List<(int?, String?, String?)> pairs(List<Map<String, Object?>> steps) => [
      for (final (:modelCall, :toolName, :answer, arguments: _)
          in pairToolCalls(transcript(steps).steps))
        (modelCall.stepIndex, toolName, answer?.content),
    ];

    test('pairs every call with its result, error message, or nothing', () {
      expect(
        pairs([
          toolResult('before any model call'),
          modelCall(calls: [toolCall('read_file'), toolCall('bad_call')]),
          toolResult('file'),
          systemMessage('Note'),
          errorMessage('unknown tool'),
          toolResult('extra'),
          modelCall(),
          modelCall(calls: [toolCall('run_command'), 'malformed']),
          {...toolResult('command'), 'type': 'RUN_COMMAND'},
          modelCall(calls: [toolCall('search_web')]),
        ]),
        [
          (1, 'read_file', 'file'),
          (1, 'bad_call', 'unknown tool'),
          (7, 'run_command', 'command'),
          (7, null, null),
          (9, 'search_web', null),
        ],
      );
    });

    test("includes each call's arguments, which may be JSON-encoded", () {
      final pairs = pairToolCalls(
        transcript([
          modelCall(
            calls: [
              toolCall('read_file', {'Path': 'a'}),
              {'name': 'read_file', 'args': '{"Path": "b"}'},
              toolCall('read_file'),
              {'name': 'read_file', 'args': '{not json'},
              {'name': 'read_file', 'args': '["a list"]'},
              {'name': 'read_file', 'args': 42},
              'malformed',
            ],
          ),
        ]).steps,
      );

      expect(
        [for (final pair in pairs) pair.arguments],
        [
          {'Path': 'a'},
          {'Path': 'b'},
          for (var i = 0; i < 5; i++) isEmpty,
        ],
      );
    });

    test('lets an unrelated error message answer a pending call', () {
      expect(
        pairs([
          modelCall(calls: [toolCall('a'), toolCall('b')]),
          {...errorMessage('model error'), 'source': 'MODEL'},
          toolResult('a result'),
          toolResult('b result'),
        ]),
        [(0, 'a', 'model error'), (0, 'b', 'a result')],
      );
    });
  });

  group('splitTurns', () {
    /// The turns in [steps] as (request, step indexes).
    List<(String?, String)> turns(List<Map<String, Object?>> steps) => [
      for (final (:userInput, :steps) in splitTurns(transcript(steps).steps))
        (userInput?.userRequest, steps.map((step) => step.stepIndex).join(',')),
    ];

    test('starts a turn at each user input', () {
      expect(
        turns([
          systemMessage('Prompt'),
          modelCall(),
          userInput('First'),
          modelCall(),
          userInput('Second'),
        ]),
        [(null, '0,1'), ('First', '2,3'), ('Second', '4')],
      );
    });

    test('leaves out steps before the first request without model calls', () {
      expect(turns([systemMessage('Prompt'), userInput('First')]), [
        ('First', '1'),
      ]);
      expect(turns([systemMessage('Prompt')]), isEmpty);
    });
  });

  group('ConversationTranscript', () {
    test('cannot be modified', () {
      final transcript = ConversationTranscript(
        conversationId: 'conv',
        path: 'path',
        steps: [TranscriptStep({})],
        subagentIds: ['sub'],
        warnings: [const TranscriptWarning('conv', 'warning')],
      );

      expect(transcript.steps.clear, throwsUnsupportedError);
      expect(transcript.subagentIds.clear, throwsUnsupportedError);
      expect(transcript.warnings.clear, throwsUnsupportedError);
    });
  });

  group('ConversationTree', () {
    test('has the first transcript as its root and cannot be modified', () {
      final root = _transcript('root');
      final tree = ConversationTree(
        transcripts: [root, _transcript('sub')],
        warnings: [const TranscriptWarning('root', 'warning')],
      );

      expect(tree.root, same(root));
      expect(tree.transcripts.clear, throwsUnsupportedError);
      expect(tree.warnings.clear, throwsUnsupportedError);
    });
  });

  group('TranscriptWarning', () {
    test('describes the conversation, step, and problem', () {
      expect(
        const TranscriptWarning('conv', 'Broken.', stepIndex: 3).toString(),
        'conv (step 3): Broken.',
      );
      expect(
        const TranscriptWarning('conv', 'Broken.').toString(),
        'conv: Broken.',
      );
    });
  });

  group('TranscriptNotFoundException', () {
    test('lists each source and its locations', () {
      expect(
        TranscriptNotFoundException('conv', [
          _FakeSource('a'),
          _FakeSource('b', searchLocations: []),
        ]).toString(),
        'Transcript not found for conversation conv. Searched:\n'
        '  a: a-location\n'
        '  b: (nothing found)',
      );
    });

    test('says when there are no sources', () {
      expect(
        TranscriptNotFoundException('conv', []).toString(),
        'Transcript not found for conversation conv. Searched: '
        '(no transcript sources)',
      );
    });
  });

  group('resolveConversationId', () {
    test('returns the given ID, trimmed', () {
      expect(
        resolveConversationId(
          ' my-id ',
          sources: [_FakeSource('a', currentConversationId: 'env')],
        ),
        'my-id',
      );
    });

    test('falls back to the first detected current conversation', () {
      for (final id in [null, '   ']) {
        expect(
          resolveConversationId(
            id,
            sources: [
              _FakeSource('a'),
              _FakeSource('b', currentConversationId: 'b-id'),
            ],
          ),
          'b-id',
        );
      }
    });

    test('returns null when nothing is detected', () {
      expect(resolveConversationId(null, sources: [_FakeSource('a')]), isNull);
    });
  });

  group('loadTranscript', () {
    test('returns the transcript from the first source that has it', () async {
      final transcript = await loadTranscript(
        'conv',
        sources: [
          _FakeSource('a'),
          _FakeSource('b', transcripts: {'conv': []}),
          _FakeSource('c', transcripts: {'conv': []}),
        ],
      );

      expect(transcript?.path, 'b/conv');
    });

    test('returns null when no source has it', () async {
      expect(await loadTranscript('conv', sources: [_FakeSource('a')]), isNull);
    });
  });

  group('loadConversationTree', () {
    test('throws when the root transcript is missing', () async {
      final source = _FakeSource('a');

      await expectLater(
        loadConversationTree('missing', sources: [source]),
        throwsA(
          isA<TranscriptNotFoundException>()
              .having((e) => e.conversationId, 'conversationId', 'missing')
              .having((e) => e.sources, 'sources', [source]),
        ),
      );
    });

    test(
      'traverses breadth-first, handling cycles and shared subagents',
      () async {
        final tree = await loadConversationTree(
          'root',
          sources: [
            _FakeSource(
              'a',
              transcripts: {
                'root': ['sub-a', 'sub-b'],
                'sub-a': ['sub-c', 'root'],
                'sub-b': ['sub-c'],
                'sub-c': [],
              },
            ),
          ],
        );

        expect(tree.transcripts.map((t) => t.conversationId), [
          'root',
          'sub-a',
          'sub-b',
          'sub-c',
        ]);
        expect(tree.warnings, isEmpty);
      },
    );

    test('loads subagents from the same source as the root', () async {
      final tree = await loadConversationTree(
        'root',
        sources: [
          _FakeSource('a', transcripts: {'sub': []}),
          _FakeSource(
            'b',
            transcripts: {
              'root': ['sub'],
              'sub': [],
            },
          ),
        ],
      );

      expect(tree.transcripts.map((t) => t.path), ['b/root', 'b/sub']);
    });

    test('skips missing and unreadable subagents, with warnings', () async {
      final tree = await loadConversationTree(
        'root',
        sources: [
          _FakeSource(
            'a',
            transcripts: {
              'root': ['unreadable', 'sub'],
              'sub': ['missing'],
            },
            unreadable: {'unreadable'},
          ),
        ],
      );

      expect(tree.transcripts.map((t) => t.conversationId), ['root', 'sub']);
      expect(tree.warnings.map((w) => '$w'), [
        "root: Can't read the transcript of subagent unreadable: Unreadable",
        'sub: Subagent missing has no transcript.',
      ]);
    });

    test("includes each transcript's warnings first", () async {
      final tree = await loadConversationTree(
        'root',
        sources: [
          _FakeSource(
            'a',
            transcripts: {
              'root': ['sub', 'missing'],
              'sub': [],
            },
            warnings: {
              'root': ['Root warning.'],
              'sub': ['Sub warning.'],
            },
          ),
        ],
      );

      expect(tree.warnings.map((w) => '$w'), [
        'root: Root warning.',
        'sub: Sub warning.',
        'root: Subagent missing has no transcript.',
      ]);
    });
  });
}

/// A transcript for [conversationId] with no steps or subagents.
ConversationTranscript _transcript(String conversationId) =>
    ConversationTranscript(
      conversationId: conversationId,
      path: conversationId,
      steps: [],
      subagentIds: [],
    );

/// An in-memory [TranscriptSource] whose transcripts are described by a map
/// from conversation ID to subagent IDs.
final class _FakeSource extends TranscriptSource {
  @override
  final String name;

  @override
  final String? currentConversationId;

  @override
  final List<String> searchLocations;

  final Map<String, List<String>> transcripts;
  final Map<String, List<String>> warnings;
  final Set<String> unreadable;

  _FakeSource(
    this.name, {
    this.currentConversationId,
    List<String>? searchLocations,
    this.transcripts = const {},
    this.warnings = const {},
    this.unreadable = const {},
  }) : searchLocations = searchLocations ?? ['$name-location'];

  @override
  Future<ConversationTranscript?> loadTranscript(String conversationId) async {
    if (unreadable.contains(conversationId)) {
      throw FileSystemException('Unreadable', conversationId);
    }
    final subagentIds = transcripts[conversationId];
    if (subagentIds == null) return null;
    return ConversationTranscript(
      conversationId: conversationId,
      path: '$name/$conversationId',
      steps: [],
      subagentIds: subagentIds,
      warnings: [
        for (final message in warnings[conversationId] ?? const <String>[])
          TranscriptWarning(conversationId, message),
      ],
    );
  }
}
