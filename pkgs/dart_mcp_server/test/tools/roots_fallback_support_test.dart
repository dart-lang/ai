// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:async/async.dart';
import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp_server/src/features_configuration.dart';
import 'package:dart_mcp_server/src/mixins/dash_cli.dart';
import 'package:dart_mcp_server/src/mixins/flutter_launcher.dart';
import 'package:dart_mcp_server/src/mixins/grep_packages.dart';
import 'package:dart_mcp_server/src/mixins/package_uri_reader.dart';
import 'package:dart_mcp_server/src/mixins/pub.dart';
import 'package:dart_mcp_server/src/mixins/roots_fallback_support.dart';
import 'package:dart_mcp_server/src/utils/names.dart';
import 'package:file/memory.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../test_harness.dart';

void main() {
  late TestHarness harness;
  final rootA = Root(uri: 'file:///a/');
  final rootB = Root(uri: 'file:///b/');

  group('RootsFallbackSupport', () {
    setUp(() async {
      harness = await TestHarness.start(
        inProcess: true,
        startFakeEditorExtension: false,
      );
    });

    Future<CallToolResult> addRoots(List<String> roots) {
      return harness.mcpServerConnection.callTool(
        CallToolRequest(
          name: ToolNames.roots.name,
          arguments: {
            ParameterNames.command: RootsCommands.add,
            ParameterNames.uris: roots,
          },
        ),
      );
    }

    Future<CallToolResult> removeRoots(List<String> roots) {
      return harness.mcpServerConnection.callTool(
        CallToolRequest(
          name: ToolNames.roots.name,
          arguments: {
            ParameterNames.command: RootsCommands.remove,
            ParameterNames.uris: roots,
          },
        ),
      );
    }

    test('registers roots tool', () async {
      final tools = await harness.mcpServerConnection.listTools(
        ListToolsRequest(),
      );
      expect(tools.tools.map((t) => t.name), contains(ToolNames.roots.name));
    });

    test('can add and remove roots', () async {
      final server = harness.serverConnectionPair.server!;

      expect(await server.roots, isEmpty);

      await addRoots([rootA.uri, rootB.uri]);
      expect(await server.roots, unorderedEquals([rootA, rootB]));

      await removeRoots([rootB.uri]);
      expect(await server.roots, unorderedEquals([rootA]));
    });

    test('normalizes schemeless absolute paths and trailing slashes', () async {
      final posixHarness = await TestHarness.start(
        inProcess: true,
        fileSystem: MemoryFileSystem(),
        startFakeEditorExtension: false,
      );
      final server = posixHarness.serverConnectionPair.server!;

      final addResult = await posixHarness.mcpServerConnection.callTool(
        CallToolRequest(
          name: ToolNames.roots.name,
          arguments: {
            ParameterNames.command: RootsCommands.add,
            ParameterNames.uris: ['/my/project'],
          },
        ),
      );
      expect(addResult.isError, isNot(true));
      expect(
        (await server.roots).map((r) => r.uri),
        unorderedEquals(['file:///my/project/']),
      );

      final duplicateAddResult = await posixHarness.mcpServerConnection
          .callTool(
            CallToolRequest(
              name: ToolNames.roots.name,
              arguments: {
                ParameterNames.command: RootsCommands.add,
                ParameterNames.uris: [
                  'file:///my/project',
                  'file:///my/project/',
                ],
              },
            ),
          );
      expect(duplicateAddResult.isError, isNot(true));
      expect(
        (await server.roots).map((r) => r.uri),
        equals(['file:///my/project/']),
      );

      final removeResult = await posixHarness.mcpServerConnection.callTool(
        CallToolRequest(
          name: ToolNames.roots.name,
          arguments: {
            ParameterNames.command: RootsCommands.remove,
            ParameterNames.uris: ['file:///my/project'],
          },
        ),
      );
      expect(removeResult.isError, isNot(true));
      expect(await server.roots, isEmpty);
    });

    test(
      'normalizes drive paths and rejects drive-less paths on Windows',
      () async {
        final windowsHarness = await TestHarness.start(
          inProcess: true,
          fileSystem: MemoryFileSystem(style: FileSystemStyle.windows),
          startFakeEditorExtension: false,
        );
        final server = windowsHarness.serverConnectionPair.server!;

        final driveLessResult = await windowsHarness.mcpServerConnection
            .callTool(
              CallToolRequest(
                name: ToolNames.roots.name,
                arguments: {
                  ParameterNames.command: RootsCommands.add,
                  ParameterNames.uris: ['/my/project'],
                },
              ),
            );
        expect(driveLessResult.isError, isTrue);
        expect(
          (driveLessResult.content.single as TextContent).text,
          contains('not a relative path'),
        );

        final driveResult = await windowsHarness.mcpServerConnection.callTool(
          CallToolRequest(
            name: ToolNames.roots.name,
            arguments: {
              ParameterNames.command: RootsCommands.add,
              ParameterNames.uris: [r'C:\my\project'],
            },
          ),
        );
        expect(driveResult.isError, isNot(true));
        expect(
          (await server.roots).map((r) => r.uri),
          unorderedEquals(['file:///C:/my/project/']),
        );
      },
    );

    test('omits roots instructions when roots tool is disabled', () async {
      final restrictedHarness = await TestHarness.start(
        inProcess: true,
        startFakeEditorExtension: false,
        featuresConfig: FeaturesConfiguration(
          disabledNames: {ToolNames.roots.name},
        ),
      );
      expect(
        restrictedHarness.serverConnectionPair.server!.instructions,
        isNot(contains('register one with `${ToolNames.roots}`')),
      );
    });

    test('rejects relative paths and non-file URIs', () async {
      final server = harness.serverConnectionPair.server!;

      final relativeResult = await addRoots(['relative/path']);
      expect(relativeResult.isError, isTrue);
      expect(
        (relativeResult.content.single as TextContent).text,
        contains('not a relative path'),
      );

      final httpResult = await addRoots(['http://example.com/project']);
      expect(httpResult.isError, isTrue);
      expect(
        (httpResult.content.single as TextContent).text,
        contains('Only file scheme URIs are allowed'),
      );

      expect(await server.roots, isEmpty);
    });

    test('remove rejects invalid URIs without modifying roots', () async {
      final server = harness.serverConnectionPair.server!;
      await addRoots([rootA.uri]);

      final relativeResult = await removeRoots(['relative/path']);
      expect(relativeResult.isError, isTrue);
      expect(
        (relativeResult.content.single as TextContent).text,
        contains('not a relative path'),
      );

      final httpResult = await removeRoots(['http://example.com/project']);
      expect(httpResult.isError, isTrue);
      expect(
        (httpResult.content.single as TextContent).text,
        contains('Only file scheme URIs are allowed'),
      );

      expect(await server.roots, unorderedEquals([rootA]));
    });

    test('can combine client and custom roots', () async {
      final server = harness.serverConnectionPair.server!;
      final notifications = StreamQueue(server.rootsListChanged);
      addTearDown(notifications.cancel);
      final clientRoot = Root(uri: 'file:///client-root/');
      final next = notifications.next;
      harness.mcpClient.addRoot(clientRoot);
      await next;
      expect(
        (await server.roots).map((r) => r.uri),
        unorderedEquals([clientRoot.uri]),
      );

      await addRoots([rootA.uri]);

      expect(
        (await server.roots).map((r) => r.uri),
        unorderedEquals([clientRoot.uri, rootA.uri]),
      );
    });

    test('Gives roots changed notifications when tools are called', () async {
      final server = harness.serverConnectionPair.server!;
      final notifications = StreamQueue(server.rootsListChanged);
      addTearDown(notifications.cancel);

      var next = notifications.next;
      await addRoots([rootA.uri]);
      await next;

      next = notifications.next;
      await removeRoots([rootA.uri]);
      await next;
    });
  });

  group('automatic root discovery', () {
    late MemoryFileSystem fileSystem;
    late TestProcessManager processManager;

    setUp(() async {
      fileSystem = MemoryFileSystem();
      processManager = TestProcessManager();
      fileSystem.file('/repo/pkg/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: pkg\n');
      fileSystem.file('/repo/pkg/lib/pkg.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('const greeting = "hi";\n');
      fileSystem.file('/repo/pkg/.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {'name': 'pkg', 'rootUri': '../', 'packageUri': 'lib/'},
            ],
          }),
        );
      fileSystem.directory('/repo/pkg/lib/sub').createSync(recursive: true);

      harness = await TestHarness.start(
        inProcess: true,
        fileSystem: fileSystem,
        processManager: processManager,
        startFakeEditorExtension: false,
        featuresConfig: FeaturesConfiguration(
          enabledNames: {
            FeatureCategory.cli.name,
            FeatureCategory.flutter.name,
          },
        ),
      );
    });

    test('pub auto-discovers nearest pubspec.yaml root', () async {
      final server = harness.serverConnectionPair.server!;
      expect(await server.roots, isEmpty);

      final result = await harness.callTool(
        CallToolRequest(
          name: PubSupport.pubTool.name,
          arguments: {
            ParameterNames.command: SupportedPubCommand.get.name,
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg'},
            ],
          },
        ),
      );
      expect(result.isError, isNot(true));
      expect((await server.roots).map((r) => r.uri), ['file:///repo/pkg/']);
    });

    test('dart_fix and dart_format auto-discover root from subdir', () async {
      final server = harness.serverConnectionPair.server!;
      expect(await server.roots, isEmpty);

      final formatResult = await harness.callTool(
        CallToolRequest(
          name: DashCliSupport.dartFormatTool.name,
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg/lib/sub'},
            ],
          },
        ),
      );
      expect(formatResult.isError, isNot(true));
      expect((await server.roots).map((r) => r.uri), ['file:///repo/pkg/']);

      final fixResult = await harness.callTool(
        CallToolRequest(
          name: DashCliSupport.dartFixTool.name,
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg'},
            ],
          },
        ),
      );
      expect(fixResult.isError, isNot(true));
    });

    test('run_tests auto-discovers root and validates coverage path', () async {
      final server = harness.serverConnectionPair.server!;
      expect(await server.roots, isEmpty);

      final escapedResult = await harness.callTool(
        CallToolRequest(
          name: DashCliSupport.runTestsTool.name,
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg'},
            ],
            ParameterNames.arguments: {'coverage': '../outside'},
          },
        ),
        expectError: true,
      );
      expect(
        (escapedResult.content.single as TextContent).text,
        contains('not allowed to escape'),
      );
      expect((await server.roots).map((r) => r.uri), ['file:///repo/pkg/']);

      final okResult = await harness.callTool(
        CallToolRequest(
          name: DashCliSupport.runTestsTool.name,
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg'},
            ],
            ParameterNames.arguments: {'coverage': 'coverage'},
          },
        ),
      );
      expect(okResult.isError, isNot(true));
    });

    test('create_project auto-discovers .git root', () async {
      fileSystem.directory('/git_repo/.git').createSync(recursive: true);
      fileSystem.directory('/git_repo/apps').createSync(recursive: true);
      final server = harness.serverConnectionPair.server!;

      final result = await harness.callTool(
        CallToolRequest(
          name: DashCliSupport.createProjectTool.name,
          arguments: {
            ParameterNames.root: 'file:///git_repo/apps',
            ParameterNames.directory: 'my_app',
            ParameterNames.projectType: 'dart',
          },
        ),
      );
      expect(result.isError, isNot(true));
      expect((await server.roots).map((r) => r.uri), ['file:///git_repo/']);
    });

    test(
      'create_project auto-discovers .git root for a missing target dir',
      () async {
        fileSystem.directory('/git_repo/.git').createSync(recursive: true);
        final server = harness.serverConnectionPair.server!;

        final result = await harness.callTool(
          CallToolRequest(
            name: DashCliSupport.createProjectTool.name,
            arguments: {
              ParameterNames.root: 'file:///git_repo/new_app',
              ParameterNames.directory: '.',
              ParameterNames.projectType: 'dart',
            },
          ),
        );
        expect(result.isError, isNot(true));
        expect((await server.roots).map((r) => r.uri), ['file:///git_repo/']);
      },
    );

    test('read_package_uris auto-discovers root from subdir', () async {
      final pkgDir = d.dir('read_pkg', [
        d.file('pubspec.yaml', 'name: read_pkg\n'),
        d.dir('lib', [d.file('pkg.dart', 'const greeting = "hi";\n')]),
        d.dir('.dart_tool', [
          d.file(
            'package_config.json',
            jsonEncode({
              'configVersion': 2,
              'packages': [
                {'name': 'read_pkg', 'rootUri': '../', 'packageUri': 'lib/'},
              ],
            }),
          ),
        ]),
      ]);
      await pkgDir.create();
      final localHarness = await TestHarness.start(
        inProcess: true,
        startFakeEditorExtension: false,
      );
      final server = localHarness.serverConnectionPair.server!;
      final pkgUri = localHarness.rootForPath(pkgDir.io.path).uri;
      final libUri = localHarness
          .rootForPath(pkgDir.io.uri.resolve('lib').toFilePath())
          .uri;

      final result = await localHarness.callTool(
        CallToolRequest(
          name: PackageUriSupport.readPackageUris.name,
          arguments: {
            ParameterNames.root: libUri,
            ParameterNames.uris: ['package:read_pkg/pkg.dart'],
          },
        ),
      );
      expect(
        result.content.map((c) => (c as TextContent).text).join('\n'),
        contains('const greeting = "hi";'),
      );
      expect((await server.roots).map((r) => r.uri), [pkgUri]);
    });

    test('rip_grep_packages auto-discovers root', () async {
      final server = harness.serverConnectionPair.server!;

      // Auto-discovery registers the root before package_config lookup runs.
      final result = await harness.callTool(
        CallToolRequest(
          name: GrepSupport.ripGrepPackagesTool.name,
          arguments: {
            ParameterNames.root: 'file:///repo/pkg',
            ParameterNames.packageNames: ['pkg'],
            ParameterNames.arguments: ['-e', 'greeting'],
          },
        ),
        expectError: true,
      );
      expect(
        (result.content.single as TextContent).text,
        contains('No package config found'),
      );
      expect((await server.roots).map((r) => r.uri), ['file:///repo/pkg/']);
    });

    test('launch_app auto-discovers root', () async {
      final server = harness.serverConnectionPair.server!;

      // Disallowed args short-circuit right after root auto-discovery.
      final result = await harness.callTool(
        CallToolRequest(
          name: FlutterLauncherSupport.launchAppTool.name,
          arguments: {
            ParameterNames.root: 'file:///repo/pkg',
            'device': 'test-device',
            'args': ['--local-engine'],
          },
        ),
        expectError: true,
      );
      expect(
        (result.content.single as TextContent).text,
        contains('disallowed flutter run options'),
      );
      expect((await server.roots).map((r) => r.uri), ['file:///repo/pkg/']);
    });

    test(
      'returns actionable error when no pubspec.yaml or .git exists',
      () async {
        fileSystem.directory('/plain/dir').createSync(recursive: true);

        final result = await harness.callTool(
          CallToolRequest(
            name: PubSupport.pubTool.name,
            arguments: {
              ParameterNames.command: SupportedPubCommand.get.name,
              ParameterNames.roots: [
                {ParameterNames.root: 'file:///plain/dir'},
              ],
            },
          ),
          expectError: true,
        );
        expect(
          (result.content.single as TextContent).text,
          allOf(
            contains('No roots set'),
            contains('no `pubspec.yaml` or `.git` was found'),
            contains('`roots` tool'),
          ),
        );
      },
    );

    test('does not auto-discover roots when roots tool is disabled', () async {
      final restrictedHarness = await TestHarness.start(
        inProcess: true,
        fileSystem: fileSystem,
        processManager: processManager,
        startFakeEditorExtension: false,
        featuresConfig: FeaturesConfiguration(
          disabledNames: {ToolNames.roots.name},
        ),
      );
      final server = restrictedHarness.serverConnectionPair.server!;

      final result = await restrictedHarness.callTool(
        CallToolRequest(
          name: PubSupport.pubTool.name,
          arguments: {
            ParameterNames.command: SupportedPubCommand.get.name,
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///repo/pkg'},
            ],
          },
        ),
        expectError: true,
      );
      expect(await server.roots, isEmpty);
      expect(
        (result.content.single as TextContent).text,
        allOf(contains('No roots set'), isNot(contains('`roots` tool'))),
      );
    });

    test('ensureRoots preserves path casing on Windows', () async {
      final windowsFs = MemoryFileSystem(style: FileSystemStyle.windows);
      windowsFs.directory(r'C:\Users\Dev\MyRoot').createSync(recursive: true);
      final windowsHarness = await TestHarness.start(
        inProcess: true,
        fileSystem: windowsFs,
        startFakeEditorExtension: false,
      );
      final server = windowsHarness.serverConnectionPair.server!;

      final roots = await server.ensureRoots(['file:///C:/Users/Dev/MyRoot']);
      expect(roots.map((r) => r.uri), ['file:///C:/Users/Dev/MyRoot/']);
    });
  });
}
