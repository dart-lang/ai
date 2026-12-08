// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:async/async.dart';
import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp_server/src/features_configuration.dart';
import 'package:dart_mcp_server/src/mixins/roots_fallback_support.dart';
import 'package:dart_mcp_server/src/utils/names.dart';
import 'package:file/memory.dart';
import 'package:test/test.dart';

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
}
