// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp_server/src/utils/analytics.dart';
import 'package:dart_mcp_server/src/utils/cli_utils.dart';
import 'package:dart_mcp_server/src/utils/names.dart';
import 'package:dart_mcp_server/src/utils/sdk.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:process/process.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

import '../test_harness.dart';

void main() {
  late MemoryFileSystem fileSystem;

  setUp(() {
    fileSystem = MemoryFileSystem();
  });

  group('can run commands', () {
    late TestProcessManager processManager;
    setUp(() async {
      processManager = TestProcessManager();
    });

    test('can run commands with exact matches for roots', () async {
      final result = await runCommandInRoots(
        CallToolRequest(
          name: 'foo',
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///bar/'},
            ],
          },
        ),
        commandForRoot: (_, _, _) => 'testCommand',
        arguments: ['a', 'b'],
        commandDescription: '',
        processManager: processManager,
        knownRoots: [Root(uri: 'file:///bar/')],
        fileSystem: fileSystem,
        sdk: Sdk(),
      );
      expect(result.isError, isNot(true));
      expect(processManager.commandsRan, [
        equalsCommand((
          command: ['testCommand', 'a', 'b'],
          workingDirectory: '/bar/',
        )),
      ]);
    });

    test(
      'can run commands with roots that are subdirectories of known roots',
      () async {
        expect(fileSystem.directory('/bar/baz').existsSync(), false);
        final result = await runCommandInRoots(
          CallToolRequest(
            name: 'foo',
            arguments: {
              ParameterNames.roots: [
                {ParameterNames.root: 'file:///bar/baz/'},
              ],
            },
          ),
          commandForRoot: (_, _, _) => 'testCommand',
          commandDescription: '',
          processManager: processManager,
          knownRoots: [Root(uri: 'file:///bar/')],
          fileSystem: fileSystem,
          sdk: Sdk(),
        );
        expect(result.isError, isNot(true));
        expect(processManager.commandsRan, [
          equalsCommand((
            command: ['testCommand'],
            workingDirectory: '/bar/baz/',
          )),
        ]);
        expect(fileSystem.directory('/bar/baz').existsSync(), true);
      },
    );

    test('can run commands with missing trailing slashes for roots', () async {
      final result = await runCommandInRoots(
        CallToolRequest(
          name: 'foo',
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///bar'},
            ],
          },
        ),
        commandForRoot: (_, _, _) => 'testCommand',
        arguments: ['a', 'b'],
        commandDescription: '',
        processManager: processManager,
        knownRoots: [Root(uri: 'file:///bar/')],
        fileSystem: fileSystem,
        sdk: Sdk(),
      );
      expect(result.isError, isNot(true));
      expect(processManager.commandsRan, [
        equalsCommand((
          command: ['testCommand', 'a', 'b'],
          workingDirectory: '/bar',
        )),
      ]);
    });

    test('can run commands with extra trailing slashes for roots', () async {
      final result = await runCommandInRoots(
        CallToolRequest(
          name: 'foo',
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///bar/'},
            ],
          },
        ),
        commandForRoot: (_, _, _) => 'testCommand',
        arguments: ['a', 'b'],
        commandDescription: '',
        processManager: processManager,
        knownRoots: [Root(uri: 'file:///bar')],
        fileSystem: fileSystem,
        sdk: Sdk(),
      );
      expect(result.isError, isNot(true));
      expect(processManager.commandsRan, [
        equalsCommand((
          command: ['testCommand', 'a', 'b'],
          workingDirectory: '/bar/',
        )),
      ]);
    });

    test('with paths inside of known roots', () async {
      // Check with registered roots that do and do not have trailing slashes.
      for (final knownRoot in ['file:///foo', 'file:///foo/']) {
        processManager.reset();
        final paths = [
          'file:///foo/',
          'file:///foo',
          './',
          '.',
          'lib/foo.dart',
        ];
        final result = await runCommandInRoots(
          CallToolRequest(
            name: 'foo',
            arguments: {
              ParameterNames.roots: [
                {
                  ParameterNames.root: 'file:///foo',
                  ParameterNames.paths: paths,
                },
                {
                  ParameterNames.root: 'file:///foo/',
                  ParameterNames.paths: paths,
                },
              ],
            },
          ),
          commandForRoot: (_, _, _) => 'fake',
          commandDescription: '',
          processManager: processManager,
          knownRoots: [Root(uri: knownRoot)],
          fileSystem: fileSystem,
          sdk: Sdk(),
        );
        expect(
          result.isError,
          isNot(true),
          reason: result.content.map((c) => (c as TextContent).text).join('\n'),
        );
        expect(
          processManager.commandsRan,
          unorderedEquals([
            equalsCommand((
              command: ['fake', ...paths],
              workingDirectory: '/foo/',
            )),
            equalsCommand((
              command: ['fake', ...paths],
              workingDirectory: '/foo',
            )),
          ]),
        );
      }
    });
  });

  group('cannot run commands', () {
    test('with roots outside of known roots', () async {
      final processManager = TestProcessManager();
      final invalidRoots = ['file:///bar/', 'file:///foo/../bar/'];
      final allRoots = ['file:///foo/', ...invalidRoots];
      final result = await runCommandInRoots(
        CallToolRequest(
          name: 'foo',
          arguments: {
            ParameterNames.roots: [
              for (var root in allRoots) {ParameterNames.root: root},
            ],
          },
        ),
        commandForRoot: (_, _, _) => 'testProcess',
        commandDescription: 'Test process',
        processManager: processManager,
        knownRoots: [Root(uri: 'file:///foo/')],
        fileSystem: fileSystem,
        sdk: Sdk(),
      );
      expect(result.isError, isTrue);
      expect(
        result.content,
        unorderedEquals([
          for (var root in invalidRoots)
            isA<TextContent>().having(
              (t) => t.text,
              'text',
              contains('Invalid root $root'),
            ),
          for (var root in allRoots)
            if (!invalidRoots.contains(root))
              isA<TextContent>().having(
                (t) => t.text,
                'text',
                allOf(contains('Test process'), contains(Uri.parse(root).path)),
              ),
        ]),
      );
    });

    test('with paths outside of known roots', () async {
      final processManager = FakeProcessManager();
      final result = await runCommandInRoots(
        CallToolRequest(
          name: 'foo',
          arguments: {
            ParameterNames.roots: [
              {
                ParameterNames.root: 'file:///foo/',
                ParameterNames.paths: [
                  'file:///bar/',
                  '../baz/',
                  'zip/../../zap/',
                  'ok.dart',
                ],
              },
            ],
          },
        ),
        commandForRoot: (_, _, _) => 'fake',
        commandDescription: '',
        processManager: processManager,
        knownRoots: [Root(uri: 'file:///foo/')],
        fileSystem: fileSystem,
        sdk: Sdk(),
      );
      expect(result.isError, isTrue);
      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          allOf(
            contains('Paths are not allowed to escape their project root'),
            contains('bar/'),
            contains('baz/'),
            contains('zap/'),
            isNot(contains('ok.dart')),
          ),
        ),
      );
    });
  });

  group('validateRootConfig', () {
    test('succeeds with a valid root and no paths', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/');
      expect(result.paths, isNull);
    });

    test('succeeds with a root that is a subdirectory of a known root', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/sub'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/sub/');
      expect(result.paths, isNull);
    });

    test('adds a trailing slash to a root without one', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/');
    });

    test('succeeds with valid paths', () {
      final paths = ['./lib', 'lib/src/stuff.dart'];
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/', ParameterNames.paths: paths},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/');
      expect(result.paths, paths);
    });

    test('uses default paths when none are provided', () {
      final defaultPaths = ['./lib'];
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/'},
        defaultPaths: defaultPaths,
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/');
      expect(result.paths, defaultPaths);
    });

    test('uses provided paths over default paths', () {
      final paths = ['./lib'];
      final defaultPaths = ['./test'];
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/', ParameterNames.paths: paths},
        defaultPaths: defaultPaths,
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNull);
      expect(result.root, isNotNull);
      expect(result.root!.uri, 'file:///project/');
      expect(result.paths, paths);
    });

    test('fails if root config is null', () {
      final result = validateRootConfig(
        null,
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNotNull);
      expect(result.root, isNull);
      expect(result.paths, isNull);
      expect(result.errorResult!.isError, isTrue);
      expect(
        (result.errorResult!.content.single as TextContent).text,
        contains('missing `root` key'),
      );
    });

    test('fails if root config is missing root key', () {
      final result = validateRootConfig(
        {},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNotNull);
      expect(result.root, isNull);
      expect(result.paths, isNull);
      expect(result.errorResult!.isError, isTrue);
      expect(
        (result.errorResult!.content.single as TextContent).text,
        contains('missing `root` key'),
      );
    });

    test('fails if root is outside of known roots', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///other/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNotNull);
      expect(result.root, isNull);
      expect(result.paths, isNull);
      expect(result.errorResult!.isError, isTrue);
      expect(
        (result.errorResult!.content.single as TextContent).text,
        contains('Invalid root file:///other/'),
      );
    });

    test('fails if root has a non-file scheme', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'http:///project/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNotNull);
      expect(result.root, isNull);
      expect(result.paths, isNull);
      expect(result.errorResult!.isError, isTrue);
      expect(
        (result.errorResult!.content.single as TextContent).text,
        contains('Only file scheme URIs are allowed'),
      );
    });

    test('fails if root is a malformed URI', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file://[::1'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult!.isError, isTrue);
      expect(
        result.errorResult!.failureReason,
        CallToolFailureReason.invalidRootPath,
      );
      expect(
        (result.errorResult!.content.single as TextContent).text,
        contains('Invalid file URI'),
      );
    });

    test('fails with paths that escape the root', () {
      final paths = ['../outside.dart', '/other/place.dart'];
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///project/', ParameterNames.paths: paths},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );

      expect(result.errorResult, isNotNull);
      expect(result.root, isNull);
      expect(result.paths, isNull);
      expect(result.errorResult!.isError, isTrue);
      expect(
        (result.errorResult!.content.single as TextContent).text,
        allOf(
          contains('Paths are not allowed to escape their project root'),
          contains('../outside.dart'),
          contains('/other/place.dart'),
        ),
      );
    });

    test('includes roots tool hint when rootsFallbackEnabled is true', () {
      fileSystem.directory('/other').createSync(recursive: true);
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///other/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
        rootsFallbackEnabled: true,
      );

      expect(
        result.errorResult!.failureReason,
        CallToolFailureReason.invalidRootPath,
      );
      expect(
        (result.errorResult!.content.single as TextContent).text,
        allOf(
          contains('- file:///project/'),
          contains('No `pubspec.yaml` or `.git` was found'),
          contains('`roots` tool'),
        ),
      );
    });

    test('omits roots tool hint when rootsFallbackEnabled is false', () {
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///other/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
        rootsFallbackEnabled: false,
      );

      expect(
        (result.errorResult!.content.single as TextContent).text,
        isNot(contains('`roots` tool')),
      );
    });

    test('reports noRootsSet when knownRoots is empty', () {
      fileSystem.directory('/other').createSync(recursive: true);
      final result = validateRootConfig(
        {ParameterNames.root: 'file:///other/'},
        knownRoots: const [],
        fileSystem: fileSystem,
      );

      expect(result.errorResult!.isError, isTrue);
      expect(
        result.errorResult!.failureReason,
        CallToolFailureReason.noRootsSet,
      );
      expect(
        (result.errorResult!.content.single as TextContent).text,
        allOf(
          contains('No roots set'),
          contains('`roots` tool'),
          contains('file:///other/'),
        ),
      );
    });

    test('reports path does not exist for missing root paths', () {
      final noRootsResult = validateRootConfig(
        {ParameterNames.root: 'file:///missing/'},
        knownRoots: const [],
        fileSystem: fileSystem,
      );
      expect(
        noRootsResult.errorResult!.failureReason,
        CallToolFailureReason.noRootsSet,
      );
      expect(
        (noRootsResult.errorResult!.content.single as TextContent).text,
        allOf(
          contains('does not exist'),
          isNot(contains('pubspec.yaml')),
          isNot(contains('`roots` tool')),
        ),
      );

      final withRootsResult = validateRootConfig(
        {ParameterNames.root: 'file:///missing/'},
        knownRoots: [Root(uri: 'file:///project/')],
        fileSystem: fileSystem,
      );
      expect(
        withRootsResult.errorResult!.failureReason,
        CallToolFailureReason.invalidRootPath,
      );
      expect(
        (withRootsResult.errorResult!.content.single as TextContent).text,
        allOf(
          contains('- file:///project/'),
          contains('does not exist'),
          isNot(contains('pubspec.yaml')),
          isNot(contains('`roots` tool')),
        ),
      );
    });
  });

  group('runCommandInRoots error handling', () {
    Future<CallToolResult> runFakeCommand({
      Map<String, Object?>? arguments,
      List<Root> knownRoots = const [],
      bool rootsFallbackEnabled = true,
    }) => runCommandInRoots(
      CallToolRequest(name: 'foo', arguments: arguments),
      commandForRoot: (_, _, _) => 'fake',
      commandDescription: '',
      processManager: FakeProcessManager(),
      knownRoots: knownRoots,
      fileSystem: fileSystem,
      sdk: Sdk(),
      rootsFallbackEnabled: rootsFallbackEnabled,
    );

    test(
      'returns noRootsSet when roots omitted and knownRoots is empty',
      () async {
        final result = await runFakeCommand();
        expect(result.isError, isTrue);
        expect(result.failureReason, CallToolFailureReason.noRootsSet);
        expect(
          (result.content.single as TextContent).text,
          allOf(contains('No roots set'), contains('`roots` tool')),
        );
      },
    );

    test('omits roots tool hint when rootsFallbackEnabled is false', () async {
      final result = await runFakeCommand(rootsFallbackEnabled: false);
      expect(result.isError, isTrue);
      expect(result.failureReason, CallToolFailureReason.noRootsSet);
      expect(
        (result.content.single as TextContent).text,
        allOf(contains('No roots set'), isNot(contains('`roots` tool'))),
      );
    });

    test('rejects an explicitly empty roots list', () async {
      final result = await runFakeCommand(
        arguments: {ParameterNames.roots: <Object?>[]},
        knownRoots: [Root(uri: 'file:///foo/')],
      );
      expect(result.isError, isTrue);
      expect(result.failureReason, CallToolFailureReason.noRootsSet);
      expect(
        (result.content.single as TextContent).text,
        contains('it was empty'),
      );
    });

    test('rejects non-empty file URI host on POSIX', () {
      expect(
        tryFromFileUri(Uri.parse('file://localhost/repo/pkg'), fileSystem),
        isNull,
      );
    });

    test('preserves failureReason from runCommandInRoot', () async {
      final result = await runFakeCommand(
        arguments: {
          ParameterNames.roots: [
            {ParameterNames.root: '/missing/scheme'},
          ],
        },
        knownRoots: [Root(uri: 'file:///foo/')],
      );
      expect(result.isError, isTrue);
      expect(result.failureReason, CallToolFailureReason.invalidRootScheme);
    });
  });

  group('discoverRootForUri', () {
    Future<String?> discover(
      String uri, {
      List<String> files = const [],
      List<String> dirs = const [],
      bool allowMissing = false,
      String? homeDirectory,
      MemoryFileSystem? fs,
    }) async {
      final targetFs = fs ?? fileSystem;
      for (final file in files) {
        targetFs.file(file).createSync(recursive: true);
      }
      for (final dir in dirs) {
        targetFs.directory(dir).createSync(recursive: true);
      }
      return (await discoverRootForUri(
        uri,
        targetFs,
        allowMissing: allowMissing,
        homeDirectory: homeDirectory,
      ))?.uri;
    }

    test('finds pubspec.yaml in the directory itself', () async {
      expect(
        await discover('file:///repo/pkg', files: ['/repo/pkg/pubspec.yaml']),
        'file:///repo/pkg/',
      );
    });

    test('walks up from a subdirectory to the nearest pubspec.yaml', () async {
      expect(
        await discover(
          'file:///repo/pkgs/a/lib/src',
          files: ['/repo/pubspec.yaml', '/repo/pkgs/a/pubspec.yaml'],
          dirs: ['/repo/pkgs/a/lib/src'],
        ),
        'file:///repo/pkgs/a/',
      );
    });

    test('walks up from a file URI to the nearest pubspec.yaml', () async {
      expect(
        await discover(
          'file:///repo/pkg/lib/main.dart',
          files: ['/repo/pkg/pubspec.yaml', '/repo/pkg/lib/main.dart'],
        ),
        'file:///repo/pkg/',
      );
    });

    test('falls back to .git directory or file (worktree)', () async {
      expect(
        await discover(
          'file:///repo/sub/dir',
          dirs: ['/repo/.git', '/repo/sub/dir'],
        ),
        'file:///repo/',
      );
      expect(
        await discover(
          'file:///worktree/sub',
          files: ['/worktree/.git'],
          dirs: ['/worktree/sub'],
        ),
        'file:///worktree/',
      );
    });

    test(
      'stops at .git instead of climbing to an outer pubspec.yaml',
      () async {
        expect(
          await discover(
            'file:///outer/inner/sub',
            files: ['/outer/pubspec.yaml'],
            dirs: ['/outer/inner/.git', '/outer/inner/sub'],
          ),
          'file:///outer/inner/',
        );
      },
    );

    test('returns null when no marker exists or URI is non-file', () async {
      expect(await discover('file:///plain/dir', dirs: ['/plain/dir']), isNull);
      expect(await discover('http://example.com/repo'), isNull);
      expect(await discover('/repo/pkg'), isNull);
    });

    test('handles missing paths according to allowMissing', () async {
      expect(
        await discover(
          'file:///repo/nonexistent',
          files: ['/repo/pubspec.yaml'],
        ),
        isNull,
      );
      expect(
        await discover(
          'file:///repo/nonexistent/sub',
          files: ['/repo/pubspec.yaml'],
          allowMissing: true,
        ),
        'file:///repo/',
      );
    });

    test('preserves path casing on Windows', () async {
      final windowsFs = MemoryFileSystem(style: FileSystemStyle.windows);
      expect(
        await discover(
          'file:///C:/Users/Dev/MyPkg/lib/src',
          files: [r'C:\Users\Dev\MyPkg\pubspec.yaml'],
          dirs: [r'C:\Users\Dev\MyPkg\lib\src'],
          homeDirectory: r'C:\Users\Dev',
          fs: windowsFs,
        ),
        'file:///C:/Users/Dev/MyPkg/',
      );
    });

    test('does not register home directory or filesystem root', () async {
      const dirs = [
        '/.git',
        '/home/user/.git',
        '/home/user/notes',
        '/tmp/scratch',
      ];
      for (final uri in [
        'file:///home/user/notes',
        'file:///home/user',
        'file:///tmp/scratch',
      ]) {
        expect(
          await discover(uri, dirs: dirs, homeDirectory: '/home/user'),
          isNull,
        );
      }
    });

    test('continues walking up on FileSystemException', () async {
      fileSystem.file('/repo/pubspec.yaml').createSync(recursive: true);
      fileSystem.directory('/repo/sub').createSync(recursive: true);
      final fs = _ThrowingTypeFileSystem(fileSystem, '/repo/sub/.git');

      final root = await discoverRootForUri('file:///repo/sub', fs);
      expect(root?.uri, 'file:///repo/');
    });

    test('rejects empty, relative, and root-relative file URIs', () async {
      fileSystem.file('/repo/pkg/pubspec.yaml').createSync(recursive: true);
      fileSystem.currentDirectory = fileSystem.directory('/repo/pkg');
      expect(await discoverRootForUri('file:.', fileSystem), isNull);
      expect(await discoverRootForUri('file://', fileSystem), isNull);

      final windowsFs = MemoryFileSystem(style: FileSystemStyle.windows);
      windowsFs.file(r'C:\repo\pkg\pubspec.yaml').createSync(recursive: true);
      windowsFs.currentDirectory = windowsFs.directory(r'C:\repo\pkg');
      expect(await discoverRootForUri('file:///repo/pkg', windowsFs), isNull);
    });
  });
}

class FakeProcessManager extends Fake implements ProcessManager {}

/// A [ForwardingFileSystem] that throws from [type] for [failPath].
class _ThrowingTypeFileSystem extends ForwardingFileSystem {
  /// The path that causes [type] to throw.
  final String failPath;

  _ThrowingTypeFileSystem(super.delegate, this.failPath);

  @override
  Future<FileSystemEntityType> type(String path, {bool followLinks = true}) {
    if (path == failPath) {
      return Future.error(FileSystemException('Permission denied', failPath));
    }
    return super.type(path, followLinks: followLinks);
  }
}
