// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:async/async.dart';
import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/src/utils/constants.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:json_rpc_2/error_code.dart' as error_code;
import 'package:json_rpc_2/json_rpc_2.dart' show RpcException;
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('jsonRpcChannel', () {
    test('decodes json objects and encodes them back', () async {
      final harness = _EdgeHarness();
      harness.wireIn.add(
        jsonEncode({Keys.jsonrpc: '2.0', Keys.method: 'notifications/test'}),
      );
      await pumpEventQueue();
      expect(harness.received.single[Keys.method], 'notifications/test');

      harness.channel.sink.add({Keys.jsonrpc: '2.0', Keys.id: 1});
      expect(jsonDecode(await harness.wire.next), {
        Keys.jsonrpc: '2.0',
        Keys.id: 1,
      });
    });

    test('answers invalid json with a parse error', () async {
      final harness = _EdgeHarness();
      harness.wireIn.add('Just some random text');

      final response = await harness.nextWireObject();
      expect(response[Keys.id], isNull);
      final error = _error(response);
      expect(error[Keys.code], error_code.PARSE_ERROR);
      expect(error[Keys.message], contains('Invalid JSON'));
    });

    test('answers a frame which is not a json object', () async {
      final harness = _EdgeHarness();
      harness.wireIn.add('42');

      final response = await harness.nextWireObject();
      expect(response[Keys.id], isNull);
      final error = _error(response);
      expect(error[Keys.code], error_code.INVALID_REQUEST);
      expect(error[Keys.message], contains('must be a JSON object'));
    });

    test('answers a batch frame with an invalid request error', () async {
      final harness = _EdgeHarness();
      harness.wireIn.add(
        jsonEncode([
          {
            Keys.jsonrpc: '2.0',
            Keys.id: 1,
            Keys.method: PingRequest.methodName,
          },
        ]),
      );

      final response = await harness.nextWireObject();
      expect(response[Keys.id], isNull);
      final error = _error(response);
      expect(error[Keys.code], error_code.INVALID_REQUEST);
      expect(error[Keys.message], contains('Batch messages are not supported'));
    });

    test('a server survives invalid frames', () async {
      final harness = _EdgeHarness(drain: false);
      final server = TestMCPServer(harness.channel);
      addTearDown(server.shutdown);

      harness.wireIn.add('Just some random text');
      final parseError = _error(await harness.nextWireObject());
      expect(parseError[Keys.code], error_code.PARSE_ERROR);

      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 1,
          Keys.method: InitializeRequest.methodName,
          Keys.params: {
            Keys.protocolVersion:
                ProtocolVersion.lastLegacyVersion.versionString,
            Keys.capabilities: <String, Object?>{},
            Keys.clientInfo: {Keys.name: 'test client', Keys.version: '0.1'},
          },
        }),
      );
      final response = await harness.nextWireObject();
      expect(response[Keys.id], 1);
      expect(response.containsKey(Keys.result), isTrue);
    });

    test('a client survives invalid frames', () async {
      final harness = _EdgeHarness(drain: false);
      final client = TestMCPClient();
      addTearDown(client.shutdown);
      final connection = client.connectServer(harness.channel);

      harness.wireIn.add('Just some random text');
      final parseError = _error(await harness.nextWireObject());
      expect(parseError[Keys.code], error_code.PARSE_ERROR);

      final initializeDone = connection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.lastLegacyVersion,
          capabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      final request = await harness.nextWireObject();
      expect(request[Keys.method], InitializeRequest.methodName);
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: request[Keys.id],
          Keys.result: {
            Keys.protocolVersion:
                ProtocolVersion.lastLegacyVersion.versionString,
            Keys.capabilities: <String, Object?>{},
            Keys.serverInfo: {Keys.name: 'test server', Keys.version: '0.1'},
          },
        }),
      );
      final result = await initializeDone;
      expect(result.serverInfo.name, 'test server');
    });
  });

  group('stdioChannel', () {
    test('speaks newline delimited json over bytes', () async {
      final input = StreamController<List<int>>();
      final output = StreamController<List<int>>();
      final channel = stdioChannel(input: input.stream, output: output.sink);

      input.add(utf8.encode('{"jsonrpc":"2.0","method":"a"}\n'));
      expect((await channel.stream.first)[Keys.method], 'a');

      channel.sink.add({Keys.jsonrpc: '2.0', Keys.id: 2});
      final line = utf8.decode(await output.stream.first);
      expect(line, endsWith('\n'));
      expect(jsonDecode(line), {Keys.jsonrpc: '2.0', Keys.id: 2});
    });
  });

  group('2026-07-28 over stdio', () {
    MCPServerInitialization modernInit({
      ClientCapabilities? capabilities,
      Implementation? clientInfo,
      LoggingLevel? logLevel,
    }) => MCPServerInitialization(
      protocolVersion: ProtocolVersion.v2026_07_28,
      clientCapabilities: capabilities ?? ClientCapabilities(),
      clientInfo:
          clientInfo ?? Implementation(name: 'stdio client', version: '1.0.0'),
      logLevel: logLevel,
    );

    test(
      'handles initializeAcrossVersions, tool calls, and input_required over '
      'stdio',
      () async {
        final client = _ElicitingClient();
        final environment = TestEnvironment(client, _DualEraStdioServer.new);
        final settled = await environment.serverConnection
            .initializeAcrossVersions(
              modernInit(
                capabilities: client.capabilities,
                logLevel: LoggingLevel.info,
              ),
            );
        expect(settled.protocolVersion, ProtocolVersion.v2026_07_28);
        expect(settled.serverInfo?.name, 'dual-era server');

        final tools = await environment.serverConnection.listTools();
        expect(tools.tools.map((t) => t.name), containsAll(['greet', 'echo']));

        final greeting = await environment.serverConnection.callTool(
          CallToolRequest(name: 'greet'),
        );
        expect((greeting.content.single as TextContent).text, 'Hello, Ada!');
        expect(environment.server.initializeCount, 1);
      },
    );

    test(
      'supports skipping server/discover with pre-settled initialization',
      () async {
        final controller = StreamChannelController<Map<String, Object?>>();
        final server = _DualEraStdioServer(controller.local);
        addTearDown(server.shutdown);
        final connection = ServerConnection.fromStreamChannel(
          controller.foreign,
          initialization: modernInit(),
        );
        addTearDown(connection.shutdown);

        final result = await connection.callTool(
          CallToolRequest(name: 'echo', arguments: {'text': 'hi'}),
        );
        expect((result.content.single as TextContent).text, 'hi');
        expect(server.initializeCount, 1);
        await server.initialized;
      },
    );

    test('serves legacy clients on the same dual-era server', () async {
      final client = _ElicitingClient();
      final environment = TestEnvironment(client, _DualEraStdioServer.new);
      final settled = await environment.serverConnection
          .initializeAcrossVersions(
            MCPServerInitialization(
              protocolVersion: ProtocolVersion.lastLegacyVersion,
              clientCapabilities: client.capabilities,
              clientInfo: client.implementation,
            ),
          );
      expect(settled.protocolVersion, ProtocolVersion.lastLegacyVersion);

      final greeting = await environment.serverConnection.callTool(
        CallToolRequest(name: 'greet'),
      );
      expect((greeting.content.single as TextContent).text, 'Hello, Ada!');
    });

    test(
      'isolates per-request _meta context across concurrent handlers',
      () async {
        final environment = TestEnvironment(
          TestMCPClient(),
          _DualEraStdioServer.new,
        );
        final logs = <String>[];
        final logSub = environment.serverConnection.onLog.listen(
          (log) => logs.add('${log.data}'),
        );
        addTearDown(logSub.cancel);

        await environment.serverConnection.initializeAcrossVersions(
          modernInit(logLevel: LoggingLevel.error),
        );

        final first = environment.serverConnection.callTool(
          CallToolRequest(
            name: 'inspect_context',
            arguments: {'tag': 'a'},
            meta: MetaWithProgressToken.fromMap({
              Keys.protocolVersionMeta:
                  ProtocolVersion.v2026_07_28.versionString,
              Keys.clientCapabilitiesMeta: <String, Object?>{},
              Keys.clientInfoMeta: {'name': 'client-a', 'version': '1.0'},
              Keys.logLevelMeta: LoggingLevel.debug.name,
            }),
          ),
        );
        final second = environment.serverConnection.callTool(
          CallToolRequest(
            name: 'inspect_context',
            arguments: {'tag': 'b'},
            meta: MetaWithProgressToken.fromMap({
              Keys.protocolVersionMeta:
                  ProtocolVersion.v2026_07_28.versionString,
              Keys.clientCapabilitiesMeta: <String, Object?>{
                Keys.sampling: <String, Object?>{},
              },
              Keys.clientInfoMeta: {'name': 'client-b', 'version': '2.0'},
            }),
          ),
        );

        await environment.server.twoInspectorsEntered.future;
        environment.server.releaseInspectors.complete();
        final results = await Future.wait([first, second]);
        await pumpEventQueue();

        expect(
          (results[0].content.single as TextContent).text,
          'a:client-a:sampling=false:level=debug',
        );
        expect(
          (results[1].content.single as TextContent).text,
          'b:client-b:sampling=true:level=error',
        );
        expect(logs, ['log-a']);
      },
    );

    test('routes subscription notifications and rejects removed methods and '
        'server requests on 2026-07-28', () async {
      final environment = TestEnvironment(
        TestMCPClient(),
        _DualEraStdioServer.new,
      );
      await environment.serverConnection.initializeAcrossVersions(modernInit());

      // Removed methods return METHOD_NOT_FOUND.
      for (final method in [
        PingRequest.methodName,
        SetLevelRequest.methodName,
        SubscribeRequest.methodName,
        InitializeRequest.methodName,
      ]) {
        await expectLater(
          environment.serverConnection.sendRequest(method),
          throwsA(
            isA<RpcException>().having(
              (e) => e.code,
              'code',
              error_code.METHOD_NOT_FOUND,
            ),
          ),
        );
      }

      // Server-to-client requests fail immediately on 2026-07-28.
      await expectLater(
        environment.server.ping(),
        throwsA(
          isA<RpcException>().having(
            (e) => e.code,
            'code',
            error_code.INTERNAL_ERROR,
          ),
        ),
      );

      // Subscription notifications fan out with subscriptionId.
      final sub = environment.serverConnection.listen(
        SubscriptionFilter(toolsListChanged: true),
      );
      final events = <SubscriptionNotification>[];
      final listener = sub.notifications.listen(events.add);
      addTearDown(listener.cancel);
      final accepted = await sub.acknowledged.timeout(
        const Duration(seconds: 5),
      );
      expect(accepted.toolsListChanged, isTrue);

      environment.server.registerTool(
        Tool(name: 'dynamic', inputSchema: ObjectSchema()),
        (_) => CallToolResult(content: const []),
      );
      await pumpEventQueue();
      expect(events, hasLength(1));
      expect(events.single.method, ToolListChangedNotification.methodName);
      await sub.close();
    });

    test('rejects unsupported versions and malformed envelopes without locking '
        'lifecycle, and ignores premature initialized notifications', () async {
      final harness = _EdgeHarness(drain: false);
      final server = _DualEraStdioServer(harness.channel);
      addTearDown(server.shutdown);

      // Premature initialized notification is ignored.
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.method: InitializedNotification.methodName,
        }),
      );

      // Non-String method returns INVALID_REQUEST without crashing the server.
      harness.wireIn.add(
        jsonEncode({Keys.jsonrpc: '2.0', Keys.id: 0, Keys.method: 7}),
      );
      final badMethod = await harness.nextWireObject();
      expect(_error(badMethod)[Keys.code], error_code.INVALID_REQUEST);

      // Legacy ping before initialize succeeds without an envelope.
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 'ping-0',
          Keys.method: PingRequest.methodName,
        }),
      );
      final pingResult = await harness.nextWireObject();
      expect(pingResult[Keys.id], 'ping-0');
      expect(pingResult[Keys.result], isA<Map>());

      // Unsupported version fails without locking lifecycle.
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 1,
          Keys.method: DiscoverRequest.methodName,
          Keys.params: {
            Keys.meta: {
              Keys.protocolVersionMeta: '2099-01-01',
              Keys.clientCapabilitiesMeta: <String, Object?>{},
            },
          },
        }),
      );
      final unsupported = await harness.nextWireObject();
      expect(
        _error(unsupported)[Keys.code],
        McpErrorCodes.unsupportedProtocolVersion,
      );

      // Malformed capability sub-object fails with INVALID_PARAMS without
      // crashing initialize or locking lifecycle.
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 2,
          Keys.method: DiscoverRequest.methodName,
          Keys.params: {
            Keys.meta: {
              Keys.protocolVersionMeta:
                  ProtocolVersion.v2026_07_28.versionString,
              Keys.clientCapabilitiesMeta: {Keys.roots: true},
            },
          },
        }),
      );
      final malformedCaps = await harness.nextWireObject();
      expect(_error(malformedCaps)[Keys.code], error_code.INVALID_PARAMS);

      // Missing envelope on server/discover fails with INVALID_PARAMS.
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 'disc-0',
          Keys.method: DiscoverRequest.methodName,
        }),
      );
      final missingMeta = await harness.nextWireObject();
      expect(_error(missingMeta)[Keys.code], error_code.INVALID_PARAMS);

      // Legacy initialize still succeeds afterwards!
      harness.wireIn.add(
        jsonEncode({
          Keys.jsonrpc: '2.0',
          Keys.id: 3,
          Keys.method: InitializeRequest.methodName,
          Keys.params: {
            Keys.protocolVersion:
                ProtocolVersion.lastLegacyVersion.versionString,
            Keys.capabilities: <String, Object?>{},
            Keys.clientInfo: {'name': 'legacy', 'version': '1.0'},
          },
        }),
      );
      final initResult = await harness.nextWireObject();
      expect(initResult[Keys.id], 3);
      expect(initResult.containsKey(Keys.result), isTrue);
    });

    test(
      'pauses pipelined requests until async initialize completes',
      () async {
        final gate = Completer<void>();
        final controller = StreamChannelController<Map<String, Object?>>();
        final server = _DualEraStdioServer(
          controller.local,
          initializeGate: gate,
        );
        addTearDown(server.shutdown);
        final connection = ServerConnection.fromStreamChannel(
          controller.foreign,
          initialization: modernInit(),
        );
        addTearDown(connection.shutdown);

        final first = connection.callTool(
          CallToolRequest(name: 'echo', arguments: {'text': 'one'}),
        );
        final second = connection.callTool(
          CallToolRequest(name: 'echo', arguments: {'text': 'two'}),
        );
        await pumpEventQueue();
        expect(server.initializeCount, 1);

        gate.complete();
        final results = await Future.wait([first, second]);
        expect((results[0].content.single as TextContent).text, 'one');
        expect((results[1].content.single as TextContent).text, 'two');
        expect(server.initializeCount, 1);
      },
    );

    test(
      'settles on 2026-07-28 when slow initialize exceeds discoverTimeout',
      () async {
        final gate = Completer<void>();
        final environment = TestEnvironment(
          TestMCPClient(),
          (channel) => _DualEraStdioServer(channel, initializeGate: gate),
        );
        Future<void>.delayed(const Duration(milliseconds: 40), gate.complete);

        final settled = await environment.serverConnection
            .initializeAcrossVersions(
              modernInit(),
              discoverTimeout: const Duration(milliseconds: 10),
            );
        expect(settled.protocolVersion, ProtocolVersion.v2026_07_28);
        expect(settled.serverInfo?.name, 'dual-era server');
      },
    );

    test('keeps connection-wide logLevel neutral and blocks request-scoped '
        'setters inside 2026-07-28 handlers', () async {
      final environment = TestEnvironment(
        TestMCPClient(),
        _DualEraStdioServer.new,
      );
      final logs = <String>[];
      final logSub = environment.serverConnection.onLog.listen(
        (log) => logs.add('${log.data}'),
      );
      addTearDown(logSub.cancel);

      await environment.serverConnection.initializeAcrossVersions(
        modernInit(logLevel: LoggingLevel.debug),
      );

      // Background log outside a request handler must not inherit request
      // #1's debug level.
      environment.server.log(LoggingLevel.debug, 'background-debug');
      await pumpEventQueue();
      expect(logs, isEmpty);

      // Setting request-scoped fields inside a 2026-07-28 handler throws.
      final result = await environment.serverConnection.callTool(
        CallToolRequest(name: 'check_setters'),
      );
      expect((result.content.single as TextContent).text, 'all-threw');
    });
  });
}

base class _ElicitingClient extends TestMCPClient with ElicitationFormSupport {
  @override
  FutureOr<ElicitResult> handleElicitation(
    ElicitRequest request,
    ServerConnection connection,
  ) => ElicitResult(action: ElicitationAction.accept, content: {'name': 'Ada'});
}

base class _DualEraStdioServer extends MCPServer
    with ToolsSupport, LoggingSupport, SubscriptionsSupport {
  _DualEraStdioServer(super.channel, {this.initializeGate})
    : super.fromStreamChannel(
        implementation: Implementation(
          name: 'dual-era server',
          version: '0.1.0',
        ),
      );

  final Completer<void>? initializeGate;
  int initializeCount = 0;
  var _enteredInspectors = 0;
  final twoInspectorsEntered = Completer<void>();
  final releaseInspectors = Completer<void>();

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) async {
    initializeCount++;
    if (initializeGate != null) await initializeGate!.future;
    registerTool(
      Tool(
        name: 'echo',
        inputSchema: Schema.object(properties: {'text': Schema.string()}),
      ),
      (request) => CallToolResult(
        content: [
          Content.text(text: request.arguments?['text'] as String? ?? ''),
        ],
      ),
    );
    registerTool(Tool(name: 'greet', inputSchema: ObjectSchema()), (request) {
      if (request.elicitResult('name') case final answer?) {
        final name = answer.content?['name'] as String? ?? 'stranger';
        return CallToolResult(content: [Content.text(text: 'Hello, $name!')]);
      }
      return InputRequiredResult(
        inputRequests: {
          'name': InputRequest.elicit(
            ElicitRequest.form(
              message: 'Your name?',
              requestedSchema: Schema.object(
                properties: {'name': Schema.string()},
                required: ['name'],
              ),
            ),
          ),
        },
      );
    });
    registerTool(
      Tool(
        name: 'inspect_context',
        inputSchema: Schema.object(properties: {'tag': Schema.string()}),
      ),
      (request) async {
        final tag = request.arguments?['tag'] as String;
        if (++_enteredInspectors == 2 && !twoInspectorsEntered.isCompleted) {
          twoInspectorsEntered.complete();
        }
        await releaseInspectors.future;
        log(LoggingLevel.info, 'log-$tag');
        return CallToolResult(
          content: [
            Content.text(
              text:
                  '$tag:${clientInfo?.name}:sampling=$supportsSampling:'
                  'level=${loggingLevel?.name}',
            ),
          ],
        );
      },
    );
    registerTool(Tool(name: 'check_setters', inputSchema: ObjectSchema()), (_) {
      final setters = <void Function()>[
        () => protocolVersion = ProtocolVersion.v2026_07_28,
        () => clientCapabilities = ClientCapabilities(),
        () => clientInfo = null,
        () => loggingLevel = LoggingLevel.debug,
      ];
      for (final setter in setters) {
        expect(setter, throwsStateError);
      }
      return CallToolResult(content: [Content.text(text: 'all-threw')]);
    });
    return super.initialize(initialization);
  }
}

/// A [jsonRpcChannel] over an in-memory pair of string controllers.
///
/// The decoded messages are collected into [received] unless `drain` is
/// false, in which case the caller owns the stream (for example by handing
/// [channel] to a server). Wire output is read through [wire] or
/// [nextWireObject].
final class _EdgeHarness {
  _EdgeHarness({bool drain = true}) {
    addTearDown(close);
    if (drain) channel.stream.listen(received.add);
  }

  final wireIn = StreamController<String>();
  final wireOut = StreamController<String>();
  final received = <Map<String, Object?>>[];

  late final channel = jsonRpcChannel(
    StreamChannel.withCloseGuarantee(wireIn.stream, wireOut.sink),
  );

  late final wire = StreamQueue(wireOut.stream);

  /// Reads the next wire frame and decodes it as a JSON object.
  Future<Map<String, Object?>> nextWireObject() async =>
      (jsonDecode(await wire.next) as Map).cast<String, Object?>();

  void close() {
    unawaited(wireIn.close());
    unawaited(wireOut.close());
    unawaited(wire.cancel(immediate: true));
  }
}

Map<String, Object?> _error(Object? response) =>
    ((response as Map)[Keys.error] as Map).cast<String, Object?>();
