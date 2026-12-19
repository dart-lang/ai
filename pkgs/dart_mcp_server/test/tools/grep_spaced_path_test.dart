// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp_server/src/mixins/grep_packages.dart';
import 'package:dart_mcp_server/src/utils/names.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_harness.dart';

void main() {
  test('rip_grep_packages searches a package whose path has a space', () async {
    final tempDir = await Directory.systemTemp.createTemp('grep_test');
    addTearDown(() => tempDir.delete(recursive: true));
    final packageDir = Directory(p.join(tempDir.path, 'my projects', 'my_pkg'));
    final libDir = Directory(p.join(packageDir.path, 'lib'));
    await libDir.create(recursive: true);
    final dartToolDir = Directory(p.join(packageDir.path, '.dart_tool'));
    await dartToolDir.create();
    await File(p.join(dartToolDir.path, 'package_config.json')).writeAsString(
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'my_pkg',
            'rootUri': '../',
            'packageUri': 'lib/',
            'languageVersion': '3.0',
          },
        ],
      }),
    );

    // ripgrep prints plain file paths, using `/` as asked by the tool.
    final matchPath = p.join(libDir.path, 'a.dart').replaceAll(r'\', '/');
    final processManager = _FakeRipGrepProcessManager(
      '$matchPath:1:void main() {}\n',
    );
    final testHarness = await TestHarness.start(
      inProcess: true,
      processManager: processManager,
      startFakeEditorExtension: false,
    );
    final root = testHarness.rootForPath(packageDir.path);
    testHarness.mcpClient.addRoot(root);

    final result = await testHarness.callTool(
      CallToolRequest(
        name: GrepSupport.ripGrepPackagesTool.name,
        arguments: {
          ParameterNames.root: root.uri,
          ParameterNames.packageNames: ['my_pkg'],
          ParameterNames.arguments: ['-e', 'void main'],
        },
      ),
    );

    final ripGrepCommand = processManager.commandsRan.last.command;
    expect(ripGrepCommand.last, libDir.path);
    expect(
      (result.content.single as TextContent).text,
      'package:my_pkg/a.dart:1:void main() {}\n',
    );
  });
}

final class _FakeRipGrepProcessManager extends TestProcessManager {
  _FakeRipGrepProcessManager(this.stdout);

  final String stdout;

  @override
  bool canRun(Object executable, {String? workingDirectory}) => true;

  @override
  Future<ProcessResult> run(
    List<Object> command, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    Encoding? stdoutEncoding = systemEncoding,
    Encoding? stderrEncoding = systemEncoding,
  }) async {
    commandsRan.add((command: command, workingDirectory: workingDirectory));
    return ProcessResult(nextPid++, 0, stdout, '');
  }
}
