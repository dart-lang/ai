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

    test(
      'lsp rejects uris outside registered roots without auto-discovering',
      () async {
        final pkgA = d.dir('lsp_root_a', [
          d.file('pubspec.yaml', 'name: lsp_root_a\n'),
          d.dir('lib', [d.file('main.dart', 'void a() {}\n')]),
        ]);
        final pkgB = d.dir('lsp_root_b', [
          d.file('pubspec.yaml', 'name: lsp_root_b\n'),
          d.dir('lib', [
            d.file('main.dart', '/// Greets.\nvoid greet(String name) {}\n'),
          ]),
        ]);
        await pkgA.create();
        await pkgB.create();
        final fileBUri = Uri.file(
          p.join(pkgB.io.path, 'lib', 'main.dart'),
        ).toString();
        final server = testHarness.serverConnectionPair.server!;

        // No roots set: does not auto-discover from uri.
        final noRootsResult = await testHarness.callTool(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.hover,
              ParameterNames.uri: fileBUri,
              ParameterNames.line: 1,
              ParameterNames.column: 6,
            },
          ),
          expectError: true,
        );
        expect(
          (noRootsResult.content.single as TextContent).text,
          contains('No roots set'),
        );
        expect(await server.roots, isEmpty);

        // Register pkgA; uri in pkgB is still rejected without auto-adding
        // pkgB.
        final rootA = testHarness.rootForPath(pkgA.io.path);
        testHarness.mcpClient.addRoot(rootA);
        await pumpEventQueue();

        for (final command in [LspCommands.hover, LspCommands.signatureHelp]) {
          final outsideResult = await testHarness.callTool(
            CallToolRequest(
              name: DartAnalyzerSupport.lspTool.name,
              arguments: {
                ParameterNames.command: command,
                ParameterNames.uri: fileBUri,
                ParameterNames.line: 1,
                ParameterNames.column: 6,
              },
            ),
            expectError: true,
          );
          expect(
            (outsideResult.content.single as TextContent).text,
            contains('not under any registered project root'),
          );
        }
        expect((await server.roots).map((r) => r.uri), [rootA.uri]);
      },
    );

    Future<String> resolveSymbols(
      String query, {
      List<String>? roots,
      TestHarness? harness,
      bool expectError = false,
    }) async {
      final target = harness ?? testHarness;
      final request = CallToolRequest(
        name: DartAnalyzerSupport.lspTool.name,
        arguments: {
          ParameterNames.command: LspCommands.resolveWorkspaceSymbol,
          ParameterNames.query: query,
          if (roots != null)
            ParameterNames.roots: [
              for (final root in roots) {ParameterNames.root: root},
            ],
        },
      );
      final result = expectError
          ? await target.callTool(request, expectError: true)
          : await target.callToolWithRetry(request);
      return (result.content.single as TextContent).text;
    }

    test(
      'lsp resolveWorkspaceSymbol auto-discovers root from provided roots',
      () async {
        final example = d.dir('lsp_explicit_root', [
          d.file('pubspec.yaml', 'name: lsp_explicit_root\n'),
          d.dir('lib', [d.file('main.dart', 'class ExplicitRootSymbol {}\n')]),
        ]);
        await example.create();
        final exampleRoot = testHarness.rootForPath(example.io.path);
        final server = testHarness.serverConnectionPair.server!;

        expect(
          await resolveSymbols('ExplicitRootSymbol', roots: [exampleRoot.uri]),
          contains('ExplicitRootSymbol'),
        );
        expect((await server.roots).map((r) => r.uri), [exampleRoot.uri]);
      },
    );

    test(
      'lsp resolveWorkspaceSymbol filters results to the provided roots',
      () async {
        final roots = <Root>[];
        for (final label in ['a', 'b', 'c']) {
          final dir = d.dir('lsp_filter_$label', [
            d.file('pubspec.yaml', 'name: lsp_filter_$label\n'),
            d.dir('lib', [
              d.file(
                '$label.dart',
                'class SharedFilterSymbol${label.toUpperCase()} {}\n',
              ),
            ]),
          ]);
          await dir.create();
          roots.add(testHarness.rootForPath(dir.io.path));
        }
        final [rootA, rootB, rootC] = roots;
        final server = testHarness.serverConnectionPair.server!;

        // Register all three roots so the analyzer indexes them.
        expect(
          await resolveSymbols(
            'SharedFilterSymbol',
            roots: [rootA.uri, rootB.uri, rootC.uri],
          ),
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
        expect(
          await resolveSymbols('SharedFilterSymbol', roots: [rootA.uri]),
          allOf(
            contains('SharedFilterSymbolA'),
            isNot(contains('SharedFilterSymbolB')),
            isNot(contains('SharedFilterSymbolC')),
          ),
        );

        // Filter to A and C.
        expect(
          await resolveSymbols(
            'SharedFilterSymbol',
            roots: [rootA.uri, rootC.uri],
          ),
          allOf(
            contains('SharedFilterSymbolA'),
            contains('SharedFilterSymbolC'),
            isNot(contains('SharedFilterSymbolB')),
          ),
        );
      },
    );

    test(
      'lsp hover auto-discovers from provided roots and validates uri',
      () async {
        final workspace = d.dir('lsp_explicit_parent', [
          d.dir('.git'),
          d.dir('nested_pkg', [
            d.file('pubspec.yaml', 'name: nested_pkg\n'),
            d.dir('lib', [
              d.file('main.dart', '/// Explicit root doc.\nvoid ping() {}\n'),
            ]),
          ]),
        ]);
        final other = d.dir('lsp_other_pkg', [
          d.file('pubspec.yaml', 'name: lsp_other_pkg\n'),
          d.dir('lib', [d.file('main.dart', 'void other() {}\n')]),
        ]);
        await workspace.create();
        await other.create();
        final parentRoot = testHarness.rootForPath(workspace.io.path);
        final fileUri = Uri.file(
          p.join(workspace.io.path, 'nested_pkg', 'lib', 'main.dart'),
        ).toString();
        final otherFileUri = Uri.file(
          p.join(other.io.path, 'lib', 'main.dart'),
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

        // URI outside the provided roots is rejected.
        final outsideResult = await testHarness.callTool(
          CallToolRequest(
            name: DartAnalyzerSupport.lspTool.name,
            arguments: {
              ParameterNames.command: LspCommands.hover,
              ParameterNames.roots: [
                {ParameterNames.root: parentRoot.uri},
              ],
              ParameterNames.uri: otherFileUri,
              ParameterNames.line: 0,
              ParameterNames.column: 5,
            },
          ),
          expectError: true,
        );
        expect(
          (outsideResult.content.single as TextContent).text,
          contains('not under any registered project root'),
        );
      },
    );

    test('lsp rejects invalid, empty, or unmarked roots', () async {
      final server = testHarness.serverConnectionPair.server!;

      expect(
        await resolveSymbols('Foo', roots: [], expectError: true),
        contains('No roots set'),
      );
      expect(
        await resolveSymbols(
          'Foo',
          roots: ['http://example.com/project'],
          expectError: true,
        ),
        contains('Only file scheme URIs are allowed'),
      );
      expect(
        await resolveSymbols(
          'Foo',
          roots: ['file:///nonexistent_lsp_root_dir'],
          expectError: true,
        ),
        allOf(
          contains('No roots set'),
          contains('no `pubspec.yaml` or `.git` was found'),
        ),
      );
      expect(await server.roots, isEmpty);
    });

    test('lsp does not auto-add roots when roots tool is disabled', () async {
      final example = d.dir('lsp_disabled_roots', [
        d.file('pubspec.yaml', 'name: lsp_disabled_roots\n'),
        d.dir('lib', [d.file('main.dart', 'class HiddenSymbol {}\n')]),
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

      expect(
        await resolveSymbols(
          'HiddenSymbol',
          roots: [exampleRoot.uri],
          harness: restrictedHarness,
          expectError: true,
        ),
        allOf(contains('No roots set'), isNot(contains('`roots` tool'))),
      );
      expect(await server.roots, isEmpty);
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
