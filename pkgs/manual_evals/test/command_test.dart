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

  group('runEnvironmentCommand', () {
    /// What the command's `report` was called with, if it was.
    (AgentEnvironment, ArgResults)? reported;
    setUp(() => reported = null);

    /// Runs a command with a `--loud` flag, whose `report` returns 7, in a
    /// process that [currentConversationId] is running, if it's given. Its
    /// source knows something about every conversation, unless
    /// [knowsNothing].
    Future<ScriptResult> run(
      List<String> args, {
      String? currentConversationId,
      bool knowsNothing = false,
    }) => captureOutput(
      (out, err) => runEnvironmentCommand(
        args,
        usage: 'Usage: inspect [options] [conversation-id]',
        parser: ArgParser()..addFlag('loud', help: 'Make more noise.'),
        source: _FakeEnvironmentSource(
          currentConversationId,
          knowsNothing: knowsNothing,
        ),
        out: out,
        err: err,
        report: (environment, options, out) {
          reported = (environment, options);
          out.writeln('Reported.');
          return 7;
        },
      ),
    );

    test('reports on the environment of the conversation', () async {
      final result = await run([
        '--loud',
        ' given ',
      ], currentConversationId: 'current');

      expect(result, (exitCode: 7, stdout: 'Reported.\n', stderr: ''));
      final (environment, options) = reported!;
      expect(environment.conversationId, 'given');
      expect(options.flag('loud'), isTrue);
    });

    test('reports on the current conversation when none is given', () async {
      final result = await run([], currentConversationId: 'current');

      expect(result.exitCode, 7, reason: result.stderr);
      expect(reported!.$1.conversationId, 'current');
    });

    test('prints the usage, with help for each option, for --help', () async {
      final result = await run(['--help']);

      expect(result.exitCode, 0);
      expect(
        result.stdout,
        allOf(
          startsWith('Usage: inspect [options] [conversation-id]\n'),
          contains('--[no-]loud'),
        ),
      );
      expect(reported, isNull);
    });

    test('rejects invalid arguments, saying why', () async {
      for (final (args, message) in [
        (['a', 'b'], 'Expected at most one conversation ID: [a, b]'),
        (['--quiet'], 'Could not find an option named "--quiet".'),
      ]) {
        final result = await run(args, currentConversationId: 'current');

        expect(result.exitCode, 64, reason: '$args');
        expect(
          result.stderr,
          allOf(startsWith('$message\n'), contains('Usage:')),
          reason: '$args',
        );
        expect(result.stdout, isEmpty, reason: '$args');
      }
      expect(reported, isNull);
    });

    test('fails, saying why, when nothing is known', () async {
      final result = await run(['given'], knowsNothing: true);

      expect(result, (
        exitCode: 1,
        stdout: '',
        stderr:
            'Nothing is known about the environment of conversation given: '
            'not asked; not told\n',
      ));
      expect(reported, isNull);
    });

    test('fails when there is no conversation to report on', () async {
      for (final args in [
        <String>[],
        [' '],
      ]) {
        final result = await run(args);

        expect(result, (
          exitCode: 64,
          stdout: '',
          stderr:
              'No conversation ID given, and no current conversation '
              'detected.\n',
        ));
      }
      expect(reported, isNull);
    });
  });
}

/// A source that knows who started any conversation, unless [knowsNothing],
/// and nothing else about it, in a process that [currentConversationId] is
/// running, if there is one.
final class _FakeEnvironmentSource(
  @override final String? currentConversationId, {
  required final bool knowsNothing,
}) extends EnvironmentSource {
  @override
  Future<AgentEnvironment> loadEnvironment(String conversationId) async {
    const notTold = Unknown('not told');
    return AgentEnvironment(
      conversationId: conversationId,
      identity: knowsNothing
          ? const Unknown('not asked')
          : Known(
              ConversationIdentity(rootId: conversationId),
              Evidence.reportedByAgentRuntime,
            ),
      workspacePaths: notTold,
      tools: notTold,
      inheritsUserCustomizations: notTold,
    );
  }
}
