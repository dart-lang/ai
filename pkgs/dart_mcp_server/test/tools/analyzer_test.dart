// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp_server/src/features_configuration.dart';
import 'package:dart_mcp_server/src/mixins/analyzer.dart';
import 'package:dart_mcp_server/src/utils/names.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;
import 'package:unified_analytics/unified_analytics.dart';

import '../test_harness.dart';

void main() {
  late TestHarness testHarness;
  late FakeAnalytics analytics;

  // TODO: Use setUpAll, currently this fails due to an apparent TestProcess
  // issue.
  setUp(() async {
    // These must run in process to inspect the analytics.
    testHarness = await TestHarness.start(inProcess: true);
    analytics =
        testHarness.serverConnectionPair.server!.analytics as FakeAnalytics;
  });

  group('analyzer tools', () {
    late Tool analyzeTool;

    setUp(() async {
      final tools = (await testHarness.mcpServerConnection.listTools()).tools;
      analyzeTool = tools.singleWhere(
        (t) => t.name == DartAnalyzerSupport.analyzeFilesTool.name,
      );
    });

    test('can analyze and re-analyze after changes', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      // Allow the notification to propagate, and the server to ask for the new
      // list of roots.
      await pumpEventQueue();

      final request = CallToolRequest(name: analyzeTool.name);
      var result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root ${exampleRoot.uri}'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains(
            "error • main.dart:1:20 • The argument type 'String' can't be "
            "assigned to the parameter type 'num'.",
          ),
        ),
      ]);

      // Change the file to fix the error
      await d.dir('example', [
        d.file('main.dart', 'void main() => 1 + 2;'),
      ]).create();
      // Wait for the file watcher to pick up the change, the default delay for
      // a polling watcher is one second.
      await Future<void>.delayed(const Duration(seconds: 1));

      result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having((t) => t.text, 'text', 'No errors'),
      ]);
    });

    test('can analyze a project with multiple errors (no paths)', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
        d.file('other.dart', 'void other() => foo;'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(name: analyzeTool.name);
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(
        result.content,
        containsAll([
          isA<TextContent>().having(
            (t) => t.text,
            'text',
            contains('# Diagnostics for root ${exampleRoot.uri}'),
          ),
          isA<TextContent>().having(
            (t) => t.text,
            'text',
            contains("error • other.dart:1:17 • Undefined name 'foo'"),
          ),
          isA<TextContent>().having(
            (t) => t.text,
            'text',
            contains(
              "error • main.dart:1:20 • The argument type 'String' can't be "
              "assigned to the parameter type 'num'.",
            ),
          ),
        ]),
      );
    });

    test('can analyze a project when roots use schemeless paths (Cursor '
        'regression #506)', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
      ]);
      await example.create();

      // Instead of file:// URI, use the raw absolute path as the client root.
      final schemelessRoot = Root(uri: example.io.path, name: 'example');
      testHarness.mcpClient.addRoot(schemelessRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              // Request uses file:// uri which doesn't match the root as
              // provided in roots/list, but should normalize to the same URI.
              ParameterNames.root: Uri.file(example.io.path).toString(),
            },
          ],
        },
      );
      final result = await testHarness.callTool(request);
      expect(result.isError, isNot(true));

      final expectedUri = Uri.file(example.io.path).toString();
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root $expectedUri'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains(
            "error • main.dart:1:20 • The argument type 'String' can't be "
            "assigned to the parameter type 'num'.",
          ),
        ),
      ]);
    });

    test('can analyze a specific file', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
        d.file('other.dart', 'void other() => foo;'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: exampleRoot.uri,
              ParameterNames.paths: ['main.dart'],
            },
          ],
        },
      );
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root ${exampleRoot.uri}'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains(
            "error • main.dart:1:20 • The argument type 'String' can't be "
            "assigned to the parameter type 'num'.",
          ),
        ),
      ]);
    });

    test('can analyze a specific directory', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
        d.dir('sub', [d.file('other.dart', 'void other() => foo;')]),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: exampleRoot.uri,
              ParameterNames.paths: ['sub'],
            },
          ],
        },
      );
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains("error • other.dart:1:17 • Undefined name 'foo'"),
        ),
      ]);
    });

    test('resolves paths against a root without a trailing slash', () async {
      final example = d.dir('example', [
        d.dir('lib', [d.file('main.dart', 'void main() => 1 + "2";')]),
      ]);
      await example.create();
      final rootUri = testHarness.rootForPath(example.io.path).uri;
      expect(rootUri, endsWith('/'));
      final exampleRoot = Root(uri: rootUri.substring(0, rootUri.length - 1));
      expect(exampleRoot.uri, isNot(endsWith('/')));
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: exampleRoot.uri,
              ParameterNames.paths: ['lib'],
            },
          ],
        },
      );
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains(
            "error • main.dart:1:20 • The argument type 'String' can't be "
            "assigned to the parameter type 'num'.",
          ),
        ),
      ]);
    });

    test('handles a non-existent path', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: exampleRoot.uri,
              ParameterNames.paths: ['not_a_real_file.dart'],
            },
          ],
        },
      );
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having((t) => t.text, 'text', 'No errors'),
      ]);
    });

    test('handles an empty paths list for a root', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + "2";'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: exampleRoot.uri,
              ParameterNames.paths: <String>[], // Empty paths
            },
          ],
        },
      );
      final result = await testHarness.callToolWithRetry(request);
      expect(result.isError, isNot(true));
      expect(result.content, [
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('# Diagnostics for root ${exampleRoot.uri}'),
        ),
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains(
            "error • main.dart:1:20 • The argument type 'String' can't be "
            "assigned to the parameter type 'num'.",
          ),
        ),
      ]);
    });

    test('handles an empty roots list', () async {
      // We still need a root registered with the server so that the
      // prerequisites check passes.
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1;'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      // PumpEventQueue isn't sufficient for this test for some reason.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {ParameterNames.roots: []},
      );
      final result = await testHarness.callToolWithRetry(
        request,
        expectError: true,
      );
      expect(result.isError, isTrue);
      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          'A list of roots was provided, but it was empty. Either omit the '
              '`roots` parameter to use the default roots, or provide a '
              'non-empty list of roots.',
        ),
      );
    });

    test('handles invalid roots list', () async {
      // We still need a root registered with the server so that the
      // prerequisites check passes.
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1;'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();

      // We won't see the expected error until the roots notification
      // propagates to the server.
      await callWithRetry(() async {
        final request = CallToolRequest(
          name: analyzeTool.name,
          arguments: {
            ParameterNames.roots: [
              {'root': 'file:///invalid/root'},
            ],
          },
        );
        final result = await testHarness.callTool(request, expectError: true);
        expect(result.isError, isTrue);
        expect(
          result.content.single,
          isA<TextContent>().having(
            (t) => t.text,
            'text',
            allOf(
              contains(
                'Invalid root file:///invalid/root, must be under one of the '
                'registered project roots:',
              ),
              contains(example.io.uri.toString()),
            ),
          ),
        );
      });
    });

    test('can analyze files in multiple roots', () async {
      final projectA = d.dir('project_a', [
        d.file('main.dart', 'void main() => 1 + "a";'),
      ]);
      await projectA.create();
      final projectARoot = testHarness.rootForPath(projectA.io.path);
      testHarness.mcpClient.addRoot(projectARoot);

      final projectB = d.dir('project_b', [
        d.file('other.dart', 'void other() => foo;'),
      ]);
      await projectB.create();
      final projectBRoot = testHarness.rootForPath(projectB.io.path);
      testHarness.mcpClient.addRoot(projectBRoot);

      await pumpEventQueue();

      final request = CallToolRequest(
        name: analyzeTool.name,
        arguments: {
          ParameterNames.roots: [
            {
              ParameterNames.root: projectARoot.uri,
              ParameterNames.paths: ['main.dart'],
            },
            {
              ParameterNames.root: projectBRoot.uri,
              ParameterNames.paths: ['other.dart'],
            },
          ],
        },
      );
      // It may take a bit for the errors to show up.
      await callWithRetry(() async {
        final result = await testHarness.callTool(request);
        expect(result.isError, isNot(true));
        expect(result.content, hasLength(4));
        expect(
          result.content,
          containsAll([
            isA<TextContent>().having(
              (t) => t.text,
              'text',
              contains('# Diagnostics for root ${projectARoot.uri}\n'),
            ),
            isA<TextContent>().having(
              (t) => t.text,
              'text',
              contains('# Diagnostics for root ${projectBRoot.uri}\n'),
            ),
            isA<TextContent>().having(
              (t) => t.text,
              'text',
              contains(
                "error • main.dart:1:20 • The argument type 'String' "
                "can't be assigned to the parameter type 'num'.",
              ),
            ),
            isA<TextContent>().having(
              (t) => t.text,
              'text',
              contains("error • other.dart:1:17 • Undefined name 'foo'"),
            ),
          ]),
        );
      }, maxTries: 10);
    });

    test('can look up symbols in a workspace', () async {
      final example = d.dir('lib', [
        d.file('awesome_class.dart', 'class MyAwesomeClass {}'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();

      final result = await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'MyAwesomeClass',
          },
        ),
      );
      expect(result.isError, isNot(true));

      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('awesome_class.dart'),
        ),
      );
    });

    test('can get signature help', () async {
      final example = d.dir('example', [
        d.file('main.dart', '''
void main() {
  printIt(x: 1);
}

/// Just prints [x].
void printIt({required int x}) {
  print(x);
}
'''),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);

      await pumpEventQueue();

      final result = await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.signatureHelp,
            ParameterNames.uri: p.join(exampleRoot.uri, 'main.dart'),
            ParameterNames.line: 1,
            ParameterNames.column: 12,
          },
        ),
      );
      expect(result.isError, isNot(true));

      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          allOf(
            contains('Just prints [x].'), // From the doc comment
            contains('printIt({required int x})'), // The actual signature
          ),
        ),
      );
    });

    test('can get hover information', () async {
      final example = d.dir('example', [
        d.file('main.dart', '''
void main() {
  printIt(x: 1);
}

/// Just prints [x].
void printIt({required int x}) {
  print(x);
}
'''),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();

      final result = await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.hover,
            ParameterNames.uri: p.join(exampleRoot.uri, 'main.dart'),
            ParameterNames.line: 1,
            ParameterNames.column: 4,
          },
        ),
      );
      expect(result.isError, isNot(true));

      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          allOf(
            contains('Just prints [x].'), // Doc comment
            contains('void printIt({required int x})'), // Function signature
            contains('void Function({required int x})'), // The type of it
          ),
        ),
      );
    });

    test('cannot analyze without roots set', () async {
      final result = await testHarness.callTool(
        CallToolRequest(name: DartAnalyzerSupport.analyzeFilesTool.name),
        expectError: true,
      );
      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('No roots set'),
        ),
      );
    });

    test('cannot look up symbols without roots set', () async {
      final result = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'DartAnalyzerSupport',
          },
        ),
        expectError: true,
      );
      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          allOf(contains('No roots set'), contains('`roots` tool')),
        ),
      );
    });

    test('auto-discovers root for analyze_files from roots argument', () async {
      final example = d.dir('auto_analyze', [
        d.file('pubspec.yaml', 'name: auto_analyze\n'),
        d.dir('lib', [
          d.file('main.dart', "void main() { int x = 'a'; print(x); }"),
        ]),
      ]);
      await example.create();
      final libRoot = testHarness.rootForPath(p.join(example.io.path, 'lib'));

      final result = await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.analyzeFilesTool.name,
          arguments: {
            ParameterNames.roots: [
              {ParameterNames.root: libRoot.uri},
            ],
          },
        ),
      );
      expect(
        result.content.map((c) => (c as TextContent).text).join('\n'),
        contains("A value of type 'String' can't be assigned"),
      );
    });

    test('auto-discovers root for lsp hover from uri argument', () async {
      final example = d.dir('auto_hover', [
        d.file('pubspec.yaml', 'name: auto_hover\n'),
        d.dir('lib', [
          d.file('main.dart', '/// Greets the caller.\nvoid greet() {}\n'),
        ]),
      ]);
      await example.create();
      final fileUri = Uri.file(
        p.join(example.io.path, 'lib', 'main.dart'),
      ).toString();

      final result = await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.hover,
            ParameterNames.uri: fileUri,
            ParameterNames.line: 1,
            ParameterNames.column: 6,
          },
        ),
      );
      expect(
        (result.content.single as TextContent).text,
        contains('Greets the caller.'),
      );
    });

    test(
      'auto-discovers root for lsp signatureHelp from uri argument',
      () async {
        final example = d.dir('auto_sig', [
          d.file('pubspec.yaml', 'name: auto_sig\n'),
          d.dir('lib', [
            d.file(
              'main.dart',
              'void greet(String name) {}\nvoid main() { greet(); }\n',
            ),
          ]),
        ]);
        await example.create();
        final fileUri = Uri.file(
          p.join(example.io.path, 'lib', 'main.dart'),
        ).toString();

        final result = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.signatureHelp,
              ParameterNames.uri: fileUri,
              ParameterNames.line: 1,
              ParameterNames.column: 20,
            },
          ),
        );
        expect(
          (result.content.single as TextContent).text,
          contains('greet(String name)'),
        );
      },
    );

    test(
      'lsp resolveWorkspaceSymbol uses provided roots directly without pubspec',
      () async {
        final example = d.dir('lsp_explicit_root', [
          d.file('main.dart', 'class ExplicitRootSymbol {}\n'),
        ]);
        await example.create();
        final exampleRoot = testHarness.rootForPath(example.io.path);
        final server = testHarness.serverConnectionPair.server!;

        final result = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
              ParameterNames.query: 'ExplicitRootSymbol',
              ParameterNames.roots: [
                {ParameterNames.root: exampleRoot.uri},
              ],
            },
          ),
        );
        expect(
          (result.content.single as TextContent).text,
          contains('ExplicitRootSymbol'),
        );
        expect((await server.roots).map((r) => r.uri), [exampleRoot.uri]);
      },
    );

    test(
      'lsp resolveWorkspaceSymbol filters results to the provided roots',
      () async {
        final dirA = d.dir('lsp_filter_a', [
          d.file('a.dart', 'class SharedFilterSymbolA {}\n'),
        ]);
        final dirB = d.dir('lsp_filter_b', [
          d.file('b.dart', 'class SharedFilterSymbolB {}\n'),
        ]);
        final dirC = d.dir('lsp_filter_c', [
          d.file('c.dart', 'class SharedFilterSymbolC {}\n'),
        ]);
        await dirA.create();
        await dirB.create();
        await dirC.create();
        final rootA = testHarness.rootForPath(dirA.io.path);
        final rootB = testHarness.rootForPath(dirB.io.path);
        final rootC = testHarness.rootForPath(dirC.io.path);
        final server = testHarness.serverConnectionPair.server!;

        // Register all three roots so the analyzer indexes them.
        final allResult = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
              ParameterNames.query: 'SharedFilterSymbol',
              ParameterNames.roots: [
                {ParameterNames.root: rootA.uri},
                {ParameterNames.root: rootB.uri},
                {ParameterNames.root: rootC.uri},
              ],
            },
          ),
        );
        expect(
          (allResult.content.single as TextContent).text,
          allOf(
            contains('SharedFilterSymbolA'),
            contains('SharedFilterSymbolB'),
            contains('SharedFilterSymbolC'),
          ),
        );
        expect(
          (await server.roots).map((r) => r.uri),
          unorderedEquals([rootA.uri, rootB.uri, rootC.uri]),
        );

        // Filter to a single root.
        final singleResult = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
              ParameterNames.query: 'SharedFilterSymbol',
              ParameterNames.roots: [
                {ParameterNames.root: rootA.uri},
              ],
            },
          ),
        );
        expect(
          (singleResult.content.single as TextContent).text,
          allOf(
            contains('SharedFilterSymbolA'),
            isNot(contains('SharedFilterSymbolB')),
            isNot(contains('SharedFilterSymbolC')),
          ),
        );

        // Filter to A and C.
        final multiResult = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
              ParameterNames.query: 'SharedFilterSymbol',
              ParameterNames.roots: [
                {ParameterNames.root: rootA.uri},
                {ParameterNames.root: rootC.uri},
              ],
            },
          ),
        );
        expect(
          (multiResult.content.single as TextContent).text,
          allOf(
            contains('SharedFilterSymbolA'),
            contains('SharedFilterSymbolC'),
            isNot(contains('SharedFilterSymbolB')),
          ),
        );
      },
    );

    test(
      'lsp hover uses provided roots directly instead of searching from uri',
      () async {
        final workspace = d.dir('lsp_explicit_parent', [
          d.dir('nested_pkg', [
            d.file('pubspec.yaml', 'name: nested_pkg\n'),
            d.dir('lib', [
              d.file('main.dart', '/// Explicit root doc.\nvoid ping() {}\n'),
            ]),
          ]),
        ]);
        await workspace.create();
        final parentRoot = testHarness.rootForPath(workspace.io.path);
        final fileUri = Uri.file(
          p.join(workspace.io.path, 'nested_pkg', 'lib', 'main.dart'),
        ).toString();
        final server = testHarness.serverConnectionPair.server!;

        final result = await testHarness.callToolWithRetry(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.hover,
              ParameterNames.roots: [
                {ParameterNames.root: parentRoot.uri},
              ],
              ParameterNames.uri: fileUri,
              ParameterNames.line: 1,
              ParameterNames.column: 6,
            },
          ),
        );
        expect(
          (result.content.single as TextContent).text,
          contains('Explicit root doc.'),
        );
        expect((await server.roots).map((r) => r.uri), [parentRoot.uri]);
      },
    );

    test('lsp rejects invalid, empty, or non-directory roots', () async {
      final server = testHarness.serverConnectionPair.server!;

      final emptyRoots = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'Foo',
            ParameterNames.roots: <Object?>[],
          },
        ),
        expectError: true,
      );
      expect(
        (emptyRoots.content.single as TextContent).text,
        contains('No roots set'),
      );

      final badScheme = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'Foo',
            ParameterNames.roots: [
              {ParameterNames.root: 'http://example.com/project'},
            ],
          },
        ),
        expectError: true,
      );
      expect(
        (badScheme.content.single as TextContent).text,
        contains('Only file scheme URIs are allowed'),
      );

      final missingDir = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'Foo',
            ParameterNames.roots: [
              {ParameterNames.root: 'file:///nonexistent_lsp_root_dir'},
            ],
          },
        ),
        expectError: true,
      );
      expect(
        (missingDir.content.single as TextContent).text,
        contains('is not an existing directory'),
      );
      expect(await server.roots, isEmpty);

      // File inside a registered root is still rejected.
      final example = d.dir('lsp_file_as_root', [
        d.file('main.dart', 'void main() {}\n'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();
      final fileUri = Uri.file(p.join(example.io.path, 'main.dart')).toString();

      final fileAsRoot = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'main',
            ParameterNames.roots: [
              {ParameterNames.root: fileUri},
            ],
          },
        ),
        expectError: true,
      );
      expect(
        (fileAsRoot.content.single as TextContent).text,
        contains('is not an existing directory'),
      );
    });

    test('lsp does not auto-add roots when roots tool is disabled', () async {
      final example = d.dir('lsp_disabled_roots', [
        d.file('main.dart', 'class HiddenSymbol {}\n'),
      ]);
      await example.create();
      final restrictedHarness = await TestHarness.start(
        inProcess: true,
        startFakeEditorExtension: false,
        featuresConfig: FeaturesConfiguration(
          disabledNames: {ToolNames.roots.name},
        ),
      );
      final exampleRoot = restrictedHarness.rootForPath(example.io.path);
      final server = restrictedHarness.serverConnectionPair.server!;

      final result = await restrictedHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
            ParameterNames.query: 'HiddenSymbol',
            ParameterNames.roots: [
              {ParameterNames.root: exampleRoot.uri},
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

    test('cannot get hover information without roots set', () async {
      final result = await testHarness.callTool(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.hover,
            ParameterNames.uri: 'file:///any/file.dart',
            ParameterNames.line: 0,
            ParameterNames.column: 0,
          },
        ),
        expectError: true,
      );
      expect(
        result.content.single,
        isA<TextContent>().having(
          (t) => t.text,
          'text',
          contains('No roots set'),
        ),
      );
    });

    test('sends diagnostic counts in analytics', () async {
      final example = d.dir('example', [
        d.file('main.dart', "void main() { int x = 'a'; print(x); }"),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();

      await testHarness.callToolWithRetry(
        CallToolRequest(name: DartAnalyzerSupport.analyzeFilesTool.name),
      );
      expect(
        analytics.sentEvents.last.eventData,
        allOf(
          containsPair(AnalysisMetrics.errorCountKey, 1),
          containsPair(AnalysisMetrics.warningCountKey, 0),
          containsPair(AnalysisMetrics.infoCountKey, isA<int>()),
          containsPair(AnalysisMetrics.unknownCountKey, 0),
        ),
      );
    });

    test('send analytics', () async {
      final example = d.dir('example', [
        d.file('main.dart', 'void main() => 1 + 2;'),
      ]);
      await example.create();
      final exampleRoot = testHarness.rootForPath(example.io.path);
      testHarness.mcpClient.addRoot(exampleRoot);
      await pumpEventQueue();

      await testHarness.callToolWithRetry(
        CallToolRequest(name: DartAnalyzerSupport.analyzeFilesTool.name),
      );
      expect(
        analytics.sentEvents.last.eventData,
        allOf(
          isNot(contains(AnalysisMetrics.applyFixesTimeMsKey)),
          containsPair(AnalysisMetrics.analyzerReadyTimeMsKey, isA<int>()),
          containsPair(AnalysisMetrics.didInitializeAnalysisServerKey, true),
          containsPair(AnalysisMetrics.errorCountKey, 0),
        ),
      );

      await testHarness.callToolWithRetry(
        CallToolRequest(
          name: DartAnalyzerSupport.lspTool.name,
          arguments: {
            ParameterNames.command: LspCommands.hover,
            ParameterNames.uri: p.join(exampleRoot.uri, 'main.dart'),
            ParameterNames.line: 0,
            ParameterNames.column: 0,
          },
        ),
      );
      expect(
        analytics.sentEvents.last.eventData,
        allOf(
          isNot(contains(AnalysisMetrics.applyFixesTimeMsKey)),
          containsPair(AnalysisMetrics.analyzerReadyTimeMsKey, isA<int>()),
          containsPair(AnalysisMetrics.didInitializeAnalysisServerKey, false),
          isNot(contains(AnalysisMetrics.errorCountKey)),
        ),
      );
    });
  });
}
