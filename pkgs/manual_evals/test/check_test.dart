// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

import 'steps.dart';

void main() {
  group('checkTranscriptFormat', () {
    List<String> problemsOf(
      List<List<Map<String, Object?>>> transcripts, {
      List<TranscriptWarning> warnings = const [],
    }) {
      final tree = ConversationTree(
        transcripts: [
          for (final (index, steps) in transcripts.indexed)
            ConversationTranscript(
              conversationId: 'conv-$index',
              path: 'conv-$index',
              steps: [
                for (final (stepIndex, step) in steps.indexed)
                  TranscriptStep({'step_index': stepIndex, ...step}),
              ],
              subagentIds: [],
            ),
        ],
        warnings: warnings,
      );
      return [for (final problem in checkTranscriptFormat(tree)) '$problem'];
    }

    test('finds no problems in a well-formed tree', () {
      expect(
        problemsOf([
          [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT'},
            _modelCall(['read_file', 'run_command']),
            _result(),
            {'type': 'SYSTEM_MESSAGE', 'source': 'SYSTEM'},
            _result(type: 'RUN_COMMAND'),
            _modelCall(['bad_call']),
            {'type': 'ERROR_MESSAGE', 'source': 'SYSTEM'},
            _modelCall(['run_command']),
          ],
          [_modelCall([], tokens: false)],
        ]),
        isEmpty,
      );
    });

    test("includes the tree's warnings first", () {
      expect(
        problemsOf(
          [
            [_modelCall([])],
          ],
          warnings: [const TranscriptWarning('conv-0', 'Warning.')],
        ),
        ['conv-0: Warning.'],
      );
    });

    test('reports transcripts without model calls', () {
      expect(
        problemsOf([
          [_modelCall([])],
          [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT'},
          ],
          [],
        ]),
        ['conv-1: No PLANNER_RESPONSE steps.'],
      );
    });

    test('reports model calls with missing or extra tool results', () {
      expect(
        problemsOf([
          [
            _modelCall(['read_file', 'run_command']),
            _result(),
            _modelCall(['read_file']),
            _result(),
            _result(),
            _modelCall(['read_file', 'run_command']),
            _result(),
          ],
        ]),
        [
          'conv-0 (step 0): Found 1 tool result for 2 tool calls.',
          'conv-0 (step 2): Found 2 tool results for 1 tool call.',
        ],
      );
    });

    test('does not count error messages as extra tool results', () {
      expect(
        problemsOf([
          [
            _modelCall(['run_command']),
            _result(),
            _result(type: 'ERROR_MESSAGE'),
          ],
        ]),
        isEmpty,
      );
    });

    test('reports extra tool results for the last model call', () {
      expect(
        problemsOf([
          [_modelCall([]), _result()],
        ]),
        ['conv-0 (step 0): Found 1 tool result for 0 tool calls.'],
      );
    });

    group('reports signs of renamed tools:', () {
      Map<String, Object?> command([String tool = 'run_command']) =>
          toolCall(tool, {'CommandLine': 'ls'});

      /// A result that is still running.
      Map<String, Object?> running(String content) => {
        ...toolResult(content),
        'status': 'RUNNING',
      };

      /// The result of a call that started the background task [taskId].
      Map<String, Object?> started(String taskId) =>
          running('Tool is running as a background task with task id: $taskId');

      test('exit codes from calls without a command argument', () {
        expect(
          problemsOf([
            [
              modelCall(
                input: 1,
                calls: [
                  toolCall('execute', {'Command': 'ls'}),
                ],
              ),
              toolResult(
                'Created At: 2026-01-01T00:00:00Z\n'
                'Command exited with code 0.',
              ),
              // Quoting a command's result isn't reporting an exit code.
              modelCall(calls: [toolCall('manage_task')]),
              toolResult('Task output:\nCommand exited with code 0.'),
              // This result may be the command's, not the task's.
              modelCall(calls: [toolCall('manage_task'), command()]),
              toolResult('Command exited with code 0.'),
              modelCall(),
            ],
          ]),
          [
            'conv-0 (step 4): Found 1 tool result for 2 tool calls.',
            'conv-0: execute results report an exit code, but its calls have '
                'no recognized command argument.',
          ],
        );
      });

      test('running results that are not background tasks', () {
        expect(
          problemsOf([
            [
              modelCall(input: 1, calls: [command(), command()]),
              running('Moved to the background as task 1.'),
              started('conv/task-2'),
              // The last model call's tools may still be running.
              modelCall(calls: [command()]),
              running(''),
            ],
          ]),
          [
            'conv-0: A run_command result is still running, but isn\'t a '
                'recognized background task.',
          ],
        );
      });

      test('unknown file-editing tools and edits without a path', () {
        expect(
          problemsOf([
            [
              modelCall(
                input: 1,
                calls: [
                  toolCall('save_file', {'FilePath': '/a/b.dart'}),
                  toolCall('write_file', {'File': 'b.dart'}),
                  // The path is inferred.
                  toolCall('write_file', {'FilePath': '/a/b.dart'}),
                  // These don't act on a file, or don't change it.
                  toolCall('create_issue', {'Title': 'Fix /a/b.dart'}),
                  toolCall('read_file', {'Path': '/a/b.dart'}),
                ],
              ),
              for (var i = 0; i < 5; i++) toolResult('Done.'),
            ],
          ]),
          [
            'conv-0: save_file looks like a file-editing tool, but isn\'t a '
                'known one.',
            'conv-0: A write_file call has no recognizable path argument.',
            'conv-0: The FilePath argument of save_file looks like a path, '
                "but isn't a known path argument.",
            'conv-0: The FilePath argument of write_file looks like a path, '
                "but isn't a known path argument.",
          ],
        );
      });

      test('arguments that look like paths but are not known ones', () {
        expect(
          problemsOf([
            [
              modelCall(
                input: 1,
                calls: [
                  toolCall('view', {'Location': '/a/b.dart'}),
                  // Each tool's argument is reported once.
                  toolCall('view', {'Location': '/a/c.dart'}),
                  // These arguments are known, or aren't what a call acts on.
                  toolCall('view', {'Path': '/a/b.dart'}),
                  toolCall('find', {'SearchDirectory': '/a/b'}),
                  toolCall('run_command', {'CommandLine': 'ls', 'Cwd': '/a/b'}),
                  // A relative path can't be told from other text.
                  toolCall('view', {'Location': 'lib/b.dart'}),
                ],
              ),
            ],
          ]),
          [
            'conv-0: The Location argument of view looks like a path, but '
                "isn't a known path argument.",
          ],
        );
      });

      test('no command reporting an exit code', () {
        List<Map<String, Object?>> commands(List<String> results) => [
          modelCall(input: 1, calls: [for (final _ in results) command()]),
          ...results.map(toolResult),
        ];
        const reworded = 'Process exited with status 0.';

        expect(
          problemsOf([
            commands([reworded, reworded]),
            commands([reworded]),
          ]),
          [
            'conv-0: None of the 3 commands that finished in the '
                'conversation or its subagents reported an exit code.',
          ],
        );
        // A few commands, such as ones that timed out, may not report one.
        expect(
          problemsOf([
            commands([reworded, reworded]),
          ]),
          isEmpty,
        );
        expect(
          problemsOf([
            commands([reworded, reworded, 'Command exited with code 1.']),
          ]),
          isEmpty,
        );
      });

      test('no background task reporting a result', () {
        List<Map<String, Object?>> tasks(String result) => [
          modelCall(input: 1, calls: [command(), command(), command()]),
          for (var i = 0; i < 3; i++) started('conv/task-$i'),
          runtimeMessage('conv/task-0', 'Task id "conv/task-0" $result'),
          modelCall(),
        ];

        expect(problemsOf([tasks('completed with status 0.')]), [
          'conv-0: None of the 3 background tasks in the conversation or '
              'its subagents reported a result.',
        ]);
        expect(
          problemsOf([
            tasks('finished with result:\nCommand exited with code 0.'),
          ]),
          isEmpty,
        );
      });
    });

    test('reports a tree in which no model call recorded token usage', () {
      expect(
        problemsOf([
          [_modelCall([], tokens: false)],
          [_modelCall([], tokens: false)],
        ]),
        [
          'conv-0: No model call in the conversation or its subagents '
              'recorded token usage.',
        ],
      );
    });
  });
}

/// A `PLANNER_RESPONSE` step that calls the tools named [toolNames], with
/// token usage if [tokens] is true.
Map<String, Object?> _modelCall(List<String> toolNames, {bool tokens = true}) =>
    {
      'type': 'PLANNER_RESPONSE',
      'source': 'MODEL',
      if (tokens) ...{'input_tokens': 10, 'output_tokens': 5},
      'tool_calls': [
        for (final name in toolNames) {'name': name},
      ],
    };

/// A tool result step of [type].
Map<String, Object?> _result({String type = 'GENERIC'}) => {
  'type': type,
  'source': 'MODEL',
};
