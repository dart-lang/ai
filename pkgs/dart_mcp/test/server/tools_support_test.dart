// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dart_mcp/server.dart';
import 'package:json_rpc_2/error_code.dart' as error_code;
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

void main() {
  test('legacy handshake initializes tools with client context', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    environment.client.capabilities.roots = RootsCapabilities(
      listChanged: true,
    );
    final initializeResult = await environment.serverConnection.initialize(
      InitializeRequest(
        protocolVersion: ProtocolVersion.oldestSupported,
        capabilities: environment.client.capabilities,
        clientInfo: environment.client.implementation,
      ),
    );

    expect(initializeResult.protocolVersion, ProtocolVersion.oldestSupported);
    expect(
      initializeResult.capabilities.tools,
      equals(Tools(listChanged: true)),
    );
    expect(
      environment.server.initializedWith?.clientCapabilities.roots,
      equals(environment.client.capabilities.roots),
    );
    expect(
      environment.server.initializedWith?.protocolVersion,
      ProtocolVersion.oldestSupported,
    );
    expect(
      environment.server.initializedWith?.clientInfo?.name,
      environment.client.implementation.name,
    );
    expect(
      environment.server.initializedWith?.clientInfo?.version,
      environment.client.implementation.version,
    );
    expect(environment.server.ready, isFalse);

    environment.serverConnection.notifyInitialized(InitializedNotification());
    expect(await environment.server.initialized, isNotNull);
    expect(environment.server.ready, isTrue);
    expect(
      (await environment.serverConnection.listTools()).tools,
      hasLength(2),
    );
  });

  test('registeredTools tracks registration and is read only', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    await environment.initializeServer();

    final server = environment.server;
    expect(server.registeredTools.keys, {'hello_world', 'echo'});
    expect(
      server.registeredTools['echo'],
      same(TestMCPServerWithTools.echo),
      reason:
          'the registered tool itself is what a transport reads a schema '
          'from',
    );

    server.unregisterTool('echo');
    expect(server.registeredTools.keys, {'hello_world'});

    // A caller that gets hold of the map must not be able to register or
    // drop a tool behind `registerTool`'s back.
    expect(
      () => server.registeredTools['echo'] = TestMCPServerWithTools.echo,
      throwsUnsupportedError,
    );
  });

  test('client can list and invoke tools from the server', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    final initializeResult = await environment.initializeServer();
    expect(
      initializeResult.capabilities.tools,
      equals(Tools(listChanged: true)),
    );

    final serverConnection = environment.serverConnection;

    final toolsResult = await serverConnection.listTools();
    expect(toolsResult.tools.length, 2);

    final tool = toolsResult.tools.firstWhere(
      (tool) => tool.name == TestMCPServerWithTools.helloWorld.name,
    );

    final result = await serverConnection.callTool(
      CallToolRequest(name: tool.name),
    );
    expect(result.isError, isNot(true));
    expect(result.content.single, TestMCPServerWithTools.helloWorldContent);

    expect(
      await serverConnection.listTools(request: ListToolsRequest()),
      toolsResult,
      reason: 'can list tools with a non-null request object',
    );
  });

  test('calling an unknown tool reports invalid params', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    await environment.initializeServer();

    await expectLater(
      environment.serverConnection.callTool(CallToolRequest(name: 'nope')),
      throwsA(
        isA<RpcException>()
            .having((e) => e.code, 'code', error_code.INVALID_PARAMS)
            .having((e) => e.message, 'message', 'Tool not found')
            .having((e) => (e.data as Map)['name'], 'data.name', 'nope'),
      ),
    );
  });

  test('client can subscribe to tool list updates from the server', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    await environment.initializeServer();

    final serverConnection = environment.serverConnection;
    final server = environment.server;

    expect(
      serverConnection.toolListChanged,
      emitsInOrder([
        ToolListChangedNotification(),
        ToolListChangedNotification(),
        null,
      ]),
    );

    server.registerTool(
      Tool(name: 'foo', inputSchema: ObjectSchema()),
      (_) => CallToolResult(content: []),
    );

    server.unregisterTool('foo');
    server.sendNotification(ToolListChangedNotification.methodName);

    // Give the notifications time to be received.
    await pumpEventQueue();

    // Need to manually close so the stream matchers can complete.
    await environment.shutdown();
  });

  test('schema validation failure returns an error', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithTools.new,
    );
    await environment.initializeServer();

    final serverConnection = environment.serverConnection;

    // Call with no arguments, should fail because 'message' is required.
    var result = await serverConnection.callTool(
      CallToolRequest(
        name: TestMCPServerWithTools.echo.name,
        arguments: const {},
      ),
    );
    expect(result.isError, isTrue);
    expect(result.content.last, isA<TextContent>());
    final textContent = result.content.last as TextContent;
    expect(
      textContent.text,
      contains('Required property "message" is missing at path #root'),
    );

    // Call with wrong type for 'message'.
    result = await serverConnection.callTool(
      CallToolRequest(
        name: TestMCPServerWithTools.echo.name,
        arguments: {'message': 123},
      ),
    );
    expect(result.isError, isTrue);
    expect(result.content.last, isA<TextContent>());
    final textContent2 = result.content.last as TextContent;
    expect(
      textContent2.text,
      contains('Value `123` is not of type `String` at path #root["message"]'),
    );
  });

  test(
    'server returns INTERNAL_ERROR when tool inputSchema is invalid',
    () async {
      final environment = TestEnvironment(
        TestMCPClient(),
        TestMCPServerWithTools.new,
      );
      await environment.initializeServer();
      final server = environment.server;
      server.registerTool(
        Tool(
          name: 'broken_schema_tool',
          inputSchema: const ObjectSchema.fromMap({
            'type': 'object',
            r'$schema': 'http://json-schema.org/draft-07/schema#',
          }),
        ),
        (_) => CallToolResult(content: []),
      );

      await expectLater(
        environment.serverConnection.callTool(
          CallToolRequest(name: 'broken_schema_tool', arguments: {}),
        ),
        throwsA(
          isA<RpcException>().having(
            (e) => e.code,
            'code',
            error_code.INTERNAL_ERROR,
          ),
        ),
      );
    },
  );
}

final class TestMCPServerWithTools extends TestMCPServer with ToolsSupport {
  TestMCPServerWithTools(super.channel);

  MCPServerInitialization? initializedWith;

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    initializedWith = initialization;
    registerTool(
      helloWorld,
      (_) => CallToolResult(content: [helloWorldContent]),
    );
    registerTool(TestMCPServerWithTools.echo, TestMCPServerWithTools.echoImpl);
    return super.initialize(initialization);
  }

  static final echo = Tool(
    name: 'echo',
    description: 'Echoes the input',
    inputSchema: ObjectSchema(
      properties: {'message': StringSchema(description: 'The message to echo')},
      required: ['message'],
    ),
  );

  static CallToolResult echoImpl(CallToolRequest request) {
    final message = request.arguments!['message'] as String;
    return CallToolResult(content: [TextContent(text: message)]);
  }

  static final helloWorld = Tool(
    name: 'hello_world',
    description: 'Says hello world!',
    inputSchema: ObjectSchema(),
    annotations: ToolAnnotations(
      destructiveHint: false,
      idempotentHint: false,
      readOnlyHint: true,
      openWorldHint: false,
      title: 'Hello World',
    ),
  );

  static final helloWorldContent = TextContent(
    text: 'hello world!',
    annotations: Annotations(priority: 0.5, audience: [Role.user]),
  );
}
