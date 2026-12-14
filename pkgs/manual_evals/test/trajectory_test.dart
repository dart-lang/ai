// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

import 'steps.dart';

void main() {
  group('summarizeTrajectory', () {
    test('splits the conversation into turns at each request', () {
      final trajectory = summarizeTrajectory(
        transcript([
          userInput('First'),
          modelCall(calls: [toolCall('read_file')]),
          toolResult('contents'),
          userInput('Second'),
          modelCall(),
        ]),
      );

      expect(trajectory.conversationId, 'conv');
      expect(
        [for (final turn in trajectory.turns) turn.request],
        ['First', 'Second'],
      );
      expect(trajectory.turns.first.toolCalls.single.toolName, 'read_file');
      expect(trajectory.turns.last.toolCalls, isEmpty);
    });

    test('labels model calls before the first request with the first '
        'message', () {
      final trajectory = summarizeTrajectory(
        transcript([
          systemMessage('The following customizations were discovered.'),
          runtimeMessage('parent', 'Review this\nchange.'),
          modelCall(),
          userInput('Later'),
        ]),
      );

      expect(
        [
          for (final turn in trajectory.turns)
            (turn.request, turn.initialMessage),
        ],
        [(null, 'Review this change.'), ('Later', null)],
      );
    });

    test('has no turns when there are no requests or model calls', () {
      expect(
        summarizeTrajectory(transcript([systemMessage('Prompt')])).turns,
        isEmpty,
      );
    });

    test('measures each turn from its earliest to its latest step', () {
      final trajectory = summarizeTrajectory(
        transcript([
          {...userInput('Go'), 'created_at': '2026-01-01T00:00:00Z'},
          {...modelCall(), 'created_at': '2026-01-01T00:10:00Z'},
          {...modelCall(), 'created_at': '2026-01-01T00:05:00Z'},
          modelCall(),
          {...userInput('Again'), 'created_at': '2026-01-01T00:20:00Z'},
          userInput('Untimed'),
        ]),
      );

      expect(
        [for (final turn in trajectory.turns) turn.duration],
        [const Duration(minutes: 10), Duration.zero, null],
      );
    });

    test(
      'records the triggered items, the first thought, and the last message',
      () {
        final trajectory = summarizeTrajectory(
          transcript([
            {
              ...userInput('Do it'),
              'content':
                  '/plan is a [Slash Command]:\n'
                  '<USER_REQUEST>\nDo it\n</USER_REQUEST>',
            },
            modelCall(
              thinking: 'First idea.  More detail!',
              content: 'Working',
            ),
            modelCall(thinking: 'Second idea.', content: 'Done\n  now'),
            modelCall(content: '  '),
          ]),
        );

        final turn = trajectory.turns.single;
        expect(turn.request, 'Do it');
        expect(turn.triggeredItems, [(name: '/plan', kind: 'Slash Command')]);
        expect(turn.firstThought, 'First idea.');
        expect(turn.lastMessage, 'Done now');
      },
    );

    test("doesn't end the first thought at an abbreviation", () {
      String? firstThought(String thinking) => summarizeTrajectory(
        transcript([userInput('Go'), modelCall(thinking: thinking)]),
      ).turns.single.firstThought;

      expect(
        firstThought('Use a tool, e.g. grep. Then stop.'),
        'Use a tool, e.g. grep.',
      );
      expect(firstThought('Done? Yes.'), 'Done?');
      expect(firstThought('  '), isNull);
    });

    test('matches results to calls across interleaved steps', () {
      final trajectory = summarizeTrajectory(
        transcript([
          userInput('Go'),
          modelCall(
            calls: [
              toolCall('read_file'),
              toolCall('bad_call'),
              toolCall('run_command'),
            ],
          ),
          toolResult('contents'),
          errorMessage('Unknown tool'),
          systemMessage('A notice.'),
          {...toolResult('Command exited with code 3.'), 'exit_code': 3},
        ]),
      );

      expect(
        [for (final call in trajectory.toolCalls) call.outcome],
        [
          ToolCallOutcome.succeeded,
          ToolCallOutcome.failed,
          ToolCallOutcome.failed,
        ],
      );
    });
  });

  group('tool calls', () {
    ToolCallSummary summarize(
      Object? call,
      List<Map<String, Object?>> answers,
    ) => summarizeTrajectory(
      transcript([
        userInput('Go'),
        modelCall(calls: [call]),
        ...answers,
      ]),
    ).toolCalls.single;

    final ls = toolCall('run_command', {'CommandLine': 'ls'});

    test('succeed when their result is done or records no status', () {
      final call = summarize(toolCall('read_file', {'Path': '/a/b.dart'}), [
        {...toolResult('contents'), 'status': 'DONE'},
      ]);

      expect(call.toolName, 'read_file');
      expect(call.path, '/a/b.dart');
      expect(call.outcome, ToolCallOutcome.succeeded);
      expect(call.failureOutput, isNull);
      expect(
        summarize(toolCall('read_file'), [toolResult('contents')]).outcome,
        ToolCallOutcome.succeeded,
      );
    });

    test('fail when their result is an error', () {
      for (final answer in [
        {...toolResult('Not found'), 'status': 'ERROR'},
        {...toolResult(''), 'error': 'Not found'},
        {...toolResult(''), 'status': 'INVALID', 'error': 'Not found'},
        errorMessage('Not found'),
      ]) {
        final call = summarize(toolCall('read_file'), [answer]);

        expect(call.outcome, ToolCallOutcome.failed, reason: '$answer');
        expect(call.failureOutput, contains('Not found'), reason: '$answer');
      }
      expect(
        summarize(ls, [
          {...toolResult('Command exited with code 0.'), 'status': 'ERROR'},
        ]).outcome,
        ToolCallOutcome.failed,
      );
    });

    test('are unfinished without a final result', () {
      expect(summarize(ls, []).outcome, ToolCallOutcome.unfinished);
      for (final status in ['RUNNING', 'CANCELED', 'INTERRUPTED']) {
        expect(
          summarize(ls, [
            {...toolResult('Partial output'), 'status': status},
          ]).outcome,
          ToolCallOutcome.unfinished,
          reason: status,
        );
      }
    });

    group('that run commands', () {
      test('fail when the command exits with a nonzero code', () {
        final failed = summarize(ls, [
          toolResult(
            'Created At: 2026-01-01T00:00:00Z\n'
            'Completed At: 2026-01-01T00:00:01Z\n'
            'Command exited with code 1.\n'
            '\n'
            'There were sandbox errors that may or may not be related.\n'
            '\n'
            'Command output:\n'
            'Some tests failed.\n',
          ),
        ]);

        expect(failed.command, 'ls');
        expect(failed.outcome, ToolCallOutcome.failed);
        expect(failed.failureOutput, 'Some tests failed.');

        for (final answer in [
          {...toolResult(''), 'type': 'RUN_COMMAND', 'exit_code': 2},
          toolResult('Command exited with code -1.'),
        ]) {
          expect(
            summarize(ls, [answer]).outcome,
            ToolCallOutcome.failed,
            reason: '$answer',
          );
        }
      });

      test('succeed when the command exits with code 0', () {
        expect(
          summarize(ls, [
            toolResult('The command exited with code 0.\nOutput:\nAll passed.'),
          ]).outcome,
          ToolCallOutcome.succeeded,
        );
      });

      test('strip the result header from the failure output', () {
        expect(
          summarize(ls, [
            toolResult(
              'Created At: 2026-01-01T00:00:00Z\n'
              'Command exited with code 2.\n'
              'ls: x: No such file',
            ),
          ]).failureOutput,
          'ls: x: No such file',
        );
      });

      test('have an unknown outcome without an exit code', () {
        for (final result in [
          'Created At: 2026-01-01T00:00:00Z\n'
              'Command timed out: 1m0s.\n\nCommand output:\npartial',
          'Created At: 2026-01-01T00:00:00Z\n'
              'Command failed to run: argument list too long.',
          // An exit code in the output isn't the command's.
          'Created At: 2026-01-01T00:00:00Z\n'
              'Command output:\n'
              'Command exited with code 1.',
        ]) {
          final call = summarize(ls, [toolResult(result)]);

          expect(call.outcome, ToolCallOutcome.unknown, reason: result);
          expect(call.failureOutput, isNull, reason: result);
        }
      });

      test('read the exit code after a repeated header', () {
        final call = summarize(ls, [
          toolResult(
            'Created At: 2026-01-01T00:00:00Z\n'
            'Completed At: 2026-01-01T00:00:01Z\n'
            'Created At: 2026-01-01T00:00:00Z\n'
            'Completed At: 2026-01-01T00:00:01Z\n'
            'Command exited with code 2.\n'
            '\n'
            'Command output:\n'
            'ls: x: No such file\n',
          ),
        ]);

        expect(call.outcome, ToolCallOutcome.failed);
        expect(call.failureOutput, 'ls: x: No such file');
      });

      test('read the exit code of truncated output', () {
        expect(
          summarize(ls, [
            toolResult(
              'Created At: 2026-01-01T00:00:00Z\n'
              "The tool's output was truncated due to being too long. "
              'Here is a preview with the middle of the output truncated:\n'
              'Command exited with code 1.\n'
              '\n'
              'Command output:\n'
              'start\n<truncated 100 bytes>\nend',
            ),
          ]).outcome,
          ToolCallOutcome.failed,
        );
      });
    });

    test("that don't run commands ignore exit codes in their result", () {
      expect(
        summarize(toolCall('read_file', {'Path': 'log.txt'}), [
          toolResult('Command exited with code 1.'),
        ]).outcome,
        ToolCallOutcome.succeeded,
      );
    });

    group('in background tasks', () {
      const taskId = 'conv/task-1';
      final started = {
        ...toolResult(
          'Created At: 2026-01-01T00:00:00Z\n'
          'Tool is running as a background task with task id: $taskId\n'
          'Task Description: ls\n'
          'Log output:\n',
        ),
        'status': 'RUNNING',
      };

      Map<String, Object?> ended(String how, String result) => runtimeMessage(
        taskId,
        'Task id "$taskId" $how with result:\n$result\n'
        'Log: file:///logs/task-1.log',
      );

      test('take the outcome of the final result', () {
        expect(
          summarize(ls, [
            started,
            ended('finished', 'Command exited with code 0.'),
          ]).outcome,
          ToolCallOutcome.succeeded,
        );

        final failed = summarize(ls, [
          started,
          ended(
            'finished',
            'Command exited with code 3.\n\nCommand output:\nbuild failed',
          ),
        ]);
        expect(failed.outcome, ToolCallOutcome.failed);
        expect(failed.failureOutput, 'build failed');

        expect(
          summarize(ls, [
            started,
            ended('failed', 'Tool execution failed'),
          ]).failureOutput,
          'Tool execution failed',
        );
      });

      test('are unfinished until they report a final result', () {
        expect(summarize(ls, [started]).outcome, ToolCallOutcome.unfinished);
        expect(
          summarize(ls, [
            started,
            ended('was canceled', 'Tool execution was canceled'),
          ]).outcome,
          ToolCallOutcome.unfinished,
        );
      });

      test(
        'that run commands have an unknown outcome without an exit code',
        () {
          expect(
            summarize(ls, [
              started,
              ended('finished', 'Command timed out: 1m0s.'),
            ]).outcome,
            ToolCallOutcome.unknown,
          );
        },
      );

      test("that don't run commands succeed when they finish", () {
        expect(
          summarize(toolCall('schedule'), [
            started,
            ended('finished', 'Timer fired.'),
          ]).outcome,
          ToolCallOutcome.succeeded,
        );
      });
    });

    test('record their query and path', () {
      final call = summarize(
        toolCall('grep_search', {'Query': 'Turn', 'SearchPath': '/a/b'}),
        [toolResult('matches')],
      );

      expect(call.query, 'Turn');
      expect(call.path, '/a/b');
    });

    test('infer the path from an argument with an absolute path', () {
      String? path(Map<String, Object?> args) =>
          summarize(toolCall('some_tool', args), []).path;

      expect(path({'FilePath': '/a/b.dart'}), '/a/b.dart');
      expect(path({'Target': r'C:\a\b.dart'}), r'C:\a\b.dart');
      expect(path({'Target': '~/b.dart'}), '~/b.dart');
      // Only the whole name of an argument makes it a working directory.
      expect(path({'NetworkingDirectory': '/a/b'}), '/a/b');
      // A known argument wins, and may hold a relative path.
      expect(path({'Other': '/a/b.dart', 'Path': 'lib/c.dart'}), 'lib/c.dart');

      for (final notAPath in [
        {'File': 'lib/a.dart'},
        {'Prompt': '/plan the work in lib/src'},
        {'Content': '/a/b.dart\nand more'},
        {'Content': '// A comment/with a slash'},
        {'Url': 'file:///a/b.dart'},
        {'Query': '/a/b.dart'},
        {'CommandLine': '/usr/bin/ls /a', 'Cwd': '/a/b'},
        {'WorkingDirectory': '/a/b'},
        {'working_dir': '/a/b'},
        {'Count': 3},
      ]) {
        expect(path(notAPath), isNull, reason: '$notAPath');
      }
    });

    test('modify files named by an inferred path', () {
      expect(
        summarize(toolCall('write_file', {'FilePath': '/a/b.dart'}), [
          toolResult('Created file.'),
        ]).modifiesFile,
        isTrue,
      );
    });

    test('prefer the Path argument to other paths', () {
      expect(
        summarize(
          toolCall('view', {'AbsolutePath': '/abs', 'Path': '/path'}),
          [],
        ).path,
        '/path',
      );
    });

    test('read JSON-encoded arguments', () {
      expect(
        summarize(
          {'name': 'run_command', 'args': '{"CommandLine": "ls"}'},
          [toolResult('Command exited with code 0.')],
        ).command,
        'ls',
      );
    });

    test('ignore malformed arguments', () {
      for (final args in ['{not json', '["a list"]', 42]) {
        final call = summarize({'name': 'run_command', 'args': args}, []);

        expect(call.toolName, 'run_command', reason: '$args');
        expect(call.command, isNull, reason: '$args');
      }
    });

    test('are named (unknown) when malformed', () {
      expect(summarize('malformed', []).toolName, '(unknown)');
    });

    test('name MCP tools called through call_mcp_tool after the tool', () {
      expect(
        summarize(
          toolCall('call_mcp_tool', {
            'ServerName': 'github',
            'ToolName': 'search_issues',
          }),
          [],
        ).toolName,
        'mcp_github_search_issues',
      );
      expect(
        summarize(
          toolCall('call_mcp_tool', {'ServerName': 'github'}),
          [],
        ).toolName,
        'call_mcp_tool',
      );
    });

    test('modify files when they edit a file and do not fail', () {
      ToolCallSummary edit(String tool, ToolCallOutcome outcome) =>
          ToolCallSummary(toolName: tool, outcome: outcome, path: 'a.dart');

      expect(
        edit('write_file', ToolCallOutcome.succeeded).modifiesFile,
        isTrue,
      );
      expect(
        edit('edit_file', ToolCallOutcome.unfinished).modifiesFile,
        isTrue,
      );
      expect(edit('edit_file', ToolCallOutcome.failed).modifiesFile, isFalse);
      expect(
        edit('read_file', ToolCallOutcome.succeeded).modifiesFile,
        isFalse,
      );
      expect(
        const ToolCallSummary(
          toolName: 'write_file',
          outcome: ToolCallOutcome.succeeded,
        ).modifiesFile,
        isFalse,
      );
    });
  });
}
