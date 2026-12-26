// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:manual_evals/src/eval/workspace.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

/// Runs Git for real in [directory], and returns what it prints, trimmed.
String _git(String directory, List<String> arguments) {
  final result = Process.runSync('git', ['-C', directory, ...arguments]);
  expect(result.exitCode, 0, reason: 'git $arguments: ${result.stderr}');
  return '${result.stdout}'.trim();
}

/// A process runner that reports that the process exited with [exitCode]
/// after writing [stderr].
ProcessRunner _runnerFailing(int exitCode, String stderr) =>
    (executable, arguments) async => ProcessResult(0, exitCode, '', stderr);

/// A process runner that can't start the process.
Future<ProcessResult> _runnerNotFound(
  String executable,
  List<String> arguments,
) => throw ProcessException(executable, arguments, 'Not found', 2);

Matcher _throwsWorkspaceException(Object? message) => throwsA(
  isA<WorkspaceException>().having((e) => e.message, 'message', message),
);

void main() {
  group('prepareWorkspace', () {
    test('creates an empty repository with a base commit', () async {
      final workspace = d.path('runs/baseline');

      final base = await prepareWorkspace(workspace);

      expect(base, matches(RegExp(r'^[0-9a-f]{40,}$')));
      expect(_git(workspace, ['rev-parse', 'HEAD']), base);
      expect(_git(workspace, ['rev-list', '--count', 'HEAD']), '1');
      expect(_git(workspace, ['status', '--porcelain']), isEmpty);
      // The repository is the workspace's own.
      expect(Directory(p.join(workspace, '.git')).existsSync(), isTrue);
    });

    test('copies and commits what is in the source', () async {
      await d.dir('source', [
        d.file('pubspec.yaml', 'name: example\n'),
        d.dir('lib', [
          d.file('example.dart', 'void main() {}\n'),
          // Nothing is left out for its name.
          d.dir('build', [d.file('builder.dart', '')]),
        ]),
        d.dir('empty'),
      ]).create();
      final workspace = d.path('run');

      await prepareWorkspace(workspace, source: d.path('source'));

      await d.dir('run', [
        d.file('pubspec.yaml', 'name: example\n'),
        d.dir('lib', [
          d.file('example.dart', 'void main() {}\n'),
          d.dir('build', [d.file('builder.dart', '')]),
        ]),
        d.dir('empty'),
      ]).validate();
      expect(_git(workspace, ['ls-files']).split('\n'), [
        'lib/build/builder.dart',
        'lib/example.dart',
        'pubspec.yaml',
      ]);
      expect(_git(workspace, ['status', '--porcelain']), isEmpty);
    });

    test("doesn't copy the source's repository", () async {
      await d.dir('source', [
        d.file('a.txt', 'a\n'),
        d.dir('.git', [d.file('HEAD', 'not a repository')]),
        d.dir('nested', [
          d.file('b.txt', 'b\n'),
          d.file('.git', 'gitdir: elsewhere'),
        ]),
      ]).create();
      final workspace = d.path('run');

      await prepareWorkspace(workspace, source: d.path('source'));

      expect(_git(workspace, ['ls-files']).split('\n'), [
        'a.txt',
        'nested/b.txt',
      ]);
      expect(File(p.join(workspace, 'nested', '.git')).existsSync(), isFalse);
    });

    test('copies what the source ignores without committing it', () async {
      await d.dir('source', [
        d.file('.gitignore', 'ignored.txt\n'),
        d.file('ignored.txt', 'i\n'),
      ]).create();
      final workspace = d.path('run');

      await prepareWorkspace(workspace, source: d.path('source'));

      expect(File(p.join(workspace, 'ignored.txt')).existsSync(), isTrue);
      expect(_git(workspace, ['ls-files']), '.gitignore');
    });

    test('copies a link as a link', () async {
      await d.dir('source', [d.file('target.txt', 't\n')]).create();
      Link(d.path('source/link.txt')).createSync('target.txt');
      final workspace = d.path('run');

      await prepareWorkspace(workspace, source: d.path('source'));

      expect(Link(p.join(workspace, 'link.txt')).targetSync(), 'target.txt');
    }, testOn: '!windows');

    test('makes commits in the workspace independent of the user', () async {
      final workspace = d.path('run');

      await prepareWorkspace(workspace);

      String config(String name) =>
          _git(workspace, ['config', '--local', name]);
      expect(config('commit.gpgsign'), 'false');
      expect(config('core.autocrlf'), 'false');
      expect(_git(workspace, ['log', '-1', '--format=%an <%ae>']), '''
${config('user.name')} <${config('user.email')}>''');
    });

    test('uses a directory that exists but is empty', () async {
      await d.dir('run').create();

      await prepareWorkspace(d.path('run'));

      expect(_git(d.path('run'), ['rev-list', '--count', 'HEAD']), '1');
    });

    test("doesn't touch a directory that isn't empty", () async {
      await d.dir('run', [d.file('kept.txt', 'kept')]).create();
      await d.dir('source', [d.file('kept.txt', 'replaced')]).create();

      await expectLater(
        prepareWorkspace(d.path('run'), source: d.path('source')),
        _throwsWorkspaceException(
          allOf(startsWith('The workspace '), endsWith("isn't empty")),
        ),
      );

      await d.dir('run', [
        d.file('kept.txt', 'kept'),
        d.nothing('.git'),
      ]).validate();
    });

    test("throws when the source isn't a directory", () async {
      await d.file('source.txt', '').create();

      for (final source in ['missing', 'source.txt']) {
        await expectLater(
          prepareWorkspace(d.path('run'), source: d.path(source)),
          _throwsWorkspaceException(endsWith("isn't a directory")),
        );
      }
      await d.nothing('run').validate();
    });

    test('throws when the workspace would be inside its source', () async {
      await d.dir('source', [d.file('a.txt', 'a\n')]).create();

      await expectLater(
        prepareWorkspace(
          d.path('source/runs/baseline'),
          source: d.path('source'),
        ),
        _throwsWorkspaceException(contains("can't be inside its source")),
      );

      await d.dir('source', [d.nothing('runs'), d.nothing('.git')]).validate();
    });

    test("throws, saying why, when Git can't be run or fails", () async {
      await expectLater(
        prepareWorkspace(d.path('one'), runProcess: _runnerNotFound),
        _throwsWorkspaceException(endsWith(": can't run `git`: Not found")),
      );
      await expectLater(
        prepareWorkspace(
          d.path('two'),
          runProcess: _runnerFailing(128, '\nfatal: not allowed\nhint: x\n'),
        ),
        _throwsWorkspaceException(
          endsWith(': `git init` exited with code 128: fatal: not allowed'),
        ),
      );
    });
  });

  group('changesSince', () {
    late String workspace;
    late String base;

    /// Creates the workspace from a source with the files `kept.txt` and
    /// `gone.txt`, and a `.gitignore` that ignores `ignored.txt`.
    setUp(() async {
      await d.dir('source', [
        d.file('kept.txt', 'one\ntwo\n'),
        d.file('gone.txt', 'x\n'),
        d.file('.gitignore', 'ignored.txt\n'),
      ]).create();
      workspace = d.path('run');
      base = await prepareWorkspace(workspace, source: d.path('source'));
    });

    /// Writes [content] to the file at [path] in the workspace.
    void write(String path, String content) => File(p.join(workspace, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    /// The changes in the workspace, each as its path, kind, and lines added
    /// and removed.
    Future<List<(String, FileChangeKind, int?, int?)>> changes() async {
      final Known(:value, :evidence) =
          await changesSince(workspace, base) as Known<List<FileChange>>;
      expect(evidence, Evidence.observedNow);
      return [
        for (final FileChange(:path, :kind, :linesAdded, :linesRemoved)
            in value)
          (path, kind, linesAdded, linesRemoved),
      ];
    }

    const added = FileChangeKind.added;
    const modified = FileChangeKind.modified;
    const deleted = FileChangeKind.deleted;

    test('finds none in a workspace that is as it was prepared', () async {
      expect(await changes(), isEmpty);
    });

    test('finds added, modified and deleted files, by path', () async {
      write('kept.txt', 'one\nTWO\nthree\n');
      File(p.join(workspace, 'gone.txt')).deleteSync();
      write('lib/new.dart', 'void main() {}\n');
      write('a.txt', 'first\nsecond');

      expect(await changes(), [
        // A last line counts without a line break after it.
        ('a.txt', added, 2, 0),
        ('gone.txt', deleted, 0, 1),
        ('kept.txt', modified, 2, 1),
        ('lib/new.dart', added, 1, 0),
      ]);
    });

    test('finds work that was committed, or staged', () async {
      write('kept.txt', 'one\n');
      write('committed.txt', 'c\n');
      _git(workspace, ['add', '--all']);
      _git(workspace, ['commit', '--quiet', '--message', 'Work']);
      write('staged.txt', 's\n');
      _git(workspace, ['add', 'staged.txt']);

      expect(await changes(), [
        ('committed.txt', added, 1, 0),
        ('kept.txt', modified, 0, 1),
        ('staged.txt', added, 1, 0),
      ]);
    });

    test("doesn't find a file that was added and then deleted", () async {
      write('temporary.txt', 't\n');
      _git(workspace, ['add', '--all']);
      _git(workspace, ['commit', '--quiet', '--message', 'Add']);
      File(p.join(workspace, 'temporary.txt')).deleteSync();
      _git(workspace, ['add', '--all']);
      _git(workspace, ['commit', '--quiet', '--message', 'Delete']);

      expect(await changes(), isEmpty);
    });

    test('leaves out what the workspace ignores', () async {
      write('ignored.txt', 'i\n');
      write('.gitignore', 'ignored.txt\nbuild/\n');
      write('build/output.txt', 'o\n');

      expect(await changes(), [('.gitignore', modified, 1, 0)]);
    });

    test("doesn't count the lines of files that aren't text", () async {
      File(p.join(workspace, 'kept.txt')).writeAsBytesSync([1, 0, 2]);
      File(p.join(workspace, 'new.bin')).writeAsBytesSync([0, 10, 10]);
      write('empty.txt', '');

      expect(await changes(), [
        ('empty.txt', added, 0, 0),
        ('kept.txt', modified, null, null),
        ('new.bin', added, null, null),
      ]);
    });

    test("doesn't change the workspace, or its index", () async {
      write('new.txt', 'n\n');
      write('kept.txt', 'changed\n');
      final statusBefore = _git(workspace, ['status', '--porcelain']);

      await changes();

      expect(_git(workspace, ['status', '--porcelain']), statusBefore);
      expect(statusBefore, contains('?? new.txt'));
    });

    test("is unknown when the base commit isn't in the workspace", () async {
      const missing = '0123456789012345678901234567890123456789';

      expect(
        await changesSince(workspace, missing),
        isA<Unknown>().having(
          (unknown) => unknown.reason,
          'reason',
          startsWith('`git diff` exited with code 128: '),
        ),
      );
    });

    test("is unknown when the workspace isn't there", () async {
      expect(
        await changesSince(d.path('missing'), base),
        isA<Unknown>().having(
          (unknown) => unknown.reason,
          'reason',
          startsWith('`git diff` exited with code '),
        ),
      );
    });

    test("is unknown when Git can't be run", () async {
      expect(
        await changesSince(workspace, base, runProcess: _runnerNotFound),
        isA<Unknown>().having(
          (unknown) => unknown.reason,
          'reason',
          "can't run `git`: Not found",
        ),
      );
    });
  });
}
