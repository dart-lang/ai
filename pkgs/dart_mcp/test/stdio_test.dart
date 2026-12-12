// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:async/async.dart' show StreamQueue, StreamSinkTransformer;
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
    test('stamps _meta envelope on subsequent requests after '
        'initializeAcrossVersions', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final client = _ElicitingTestClient();
      addTearDown(client.shutdown);
      final connection = client.connectServer(harness.clientChannel);

      final initialized = await connection.initializeAcrossVersions(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
          logLevel: LoggingLevel.info,
        ),
      );
      expect(initialized.protocolVersion, ProtocolVersion.v2026_07_28);
      expect(initialized.serverInfo?.name, 'dual-era stdio server');
      expect(initialized.capabilities.tools?.listChanged, isTrue);

      final tools = await connection.listTools();
      expect(tools.tools.map((t) => t.name), contains('echo_state'));

      final first = await connection.callTool(
        CallToolRequest(
          name: 'echo_state',
          meta: MetaWithProgressToken(progressToken: ProgressToken('pt-1')),
        ),
      );
      expect((first.content.single as TextContent).text, 'count:1');

      final second = await connection.callTool(
        CallToolRequest(name: 'echo_state'),
      );
      expect(
        (second.content.single as TextContent).text,
        'count:2',
        reason: 'long-lived server state persists across requests',
      );

      final outgoingRequests = harness.sentMessages.where(
        (m) => m.containsKey(Keys.id) && m.containsKey(Keys.method),
      );
      for (final request in outgoingRequests) {
        final params = request[Keys.params] as Map<String, Object?>;
        final meta = params[Keys.meta] as Map<String, Object?>;
        expect(meta[Keys.protocolVersionMeta], '2026-07-28');
        expect(meta[Keys.clientCapabilitiesMeta], {
          'elicitation': {'form': <String, Object?>{}},
        });
        expect(meta[Keys.clientInfoMeta], {
          Keys.name: 'test client',
          Keys.version: '0.1.0',
        });
        expect(meta[Keys.logLevelMeta], 'info');
      }
      final callWithToken = harness.sentMessages.firstWhere(
        (m) =>
            m[Keys.method] == CallToolRequest.methodName &&
            ((m[Keys.params] as Map)[Keys.meta] as Map).containsKey(
              Keys.progressToken,
            ),
      );
      expect(
        ((callWithToken[Keys.params] as Map)[Keys.meta] as Map)[Keys
            .progressToken],
        'pt-1',
      );
    });

    test('supports modern-only clients skipping server/discover via connection '
        'initialization', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final client = TestMCPClient();
      addTearDown(client.shutdown);
      final connection = ServerConnection.fromStreamChannel(
        harness.clientChannel,
        initialization: MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      addTearDown(connection.shutdown);

      final tools = await connection.listTools();
      expect(tools.tools.map((t) => t.name), contains('greet'));
      expect(harness.server.ready, isTrue);
      expect(
        harness.sentMessages.map((m) => m[Keys.method]),
        isNot(contains(DiscoverRequest.methodName)),
      );
    });

    test('handles 2026-07-28 input_required round trips over stdio', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final client = _ElicitingTestClient();
      addTearDown(client.shutdown);
      final connection = client.connectServer(harness.clientChannel);

      final initialized = await connection.initializeAcrossVersions(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      expect(initialized.protocolVersion, ProtocolVersion.v2026_07_28);

      final result = await connection.callTool(CallToolRequest(name: 'greet'));
      expect((result.content.single as TextContent).text, 'Hello, world!');
      expect(client.elicitationCalls, 1);
    });

    test('serves legacy clients on the same dual-era server', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final client = _ElicitingTestClient();
      addTearDown(client.shutdown);
      final connection = client.connectServer(harness.clientChannel);

      final initialized = await connection.initializeAcrossVersions(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.lastLegacyVersion,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      expect(initialized.protocolVersion, ProtocolVersion.lastLegacyVersion);

      expect(await connection.ping(), isTrue);
      final result = await connection.callTool(CallToolRequest(name: 'greet'));
      expect((result.content.single as TextContent).text, 'Hello, world!');
      expect(client.elicitationCalls, 1);

      await expectLater(
        connection.discover(
          protocolVersion: ProtocolVersion.v2026_07_28,
          capabilities: client.capabilities,
        ),
        throwsA(
          isA<RpcException>().having(
            (e) => e.code,
            'code',
            error_code.METHOD_NOT_FOUND,
          ),
        ),
      );
    });

    test(
      'isolates per-request _meta context across concurrent stdio requests',
      () async {
        final harness = _StdioHarness(_DualEraStdioServer.new);
        final firstEntered = Completer<void>();
        final releaseFirst = Completer<void>();
        harness.server.onSlowContext = () async {
          if (!firstEntered.isCompleted) firstEntered.complete();
          await releaseFirst.future;
        };

        final wire = StreamQueue(harness.clientChannel.stream);
        addTearDown(() => wire.cancel(immediate: true));

        // Initialize with a distinct envelope so request 1 proves per-request
        // isolation rather than matching the initial values.
        harness.clientChannel.sink.add(
          _modernRequest(0, DiscoverRequest.methodName, logLevel: 'warning'),
        );
        final discoverReply = await wire.next;
        expect(discoverReply[Keys.id], 0);

        harness.clientChannel.sink.add(
          _modernRequest(
            1,
            CallToolRequest.methodName,
            params: {Keys.name: 'slow_context'},
            capabilities: {
              'elicitation': {'form': <String, Object?>{}},
            },
            clientInfo: {Keys.name: 'first', Keys.version: '1'},
            logLevel: LoggingLevel.debug.name,
          ),
        );
        await firstEntered.future;

        harness.clientChannel.sink.add(
          _modernRequest(
            2,
            CallToolRequest.methodName,
            params: {Keys.name: 'fast_context'},
            logLevel: LoggingLevel.error.name,
          ),
        );
        final secondResponse = await wire.next;
        expect(secondResponse[Keys.id], 2);
        final secondText =
            (((secondResponse[Keys.result] as Map)[Keys.content] as List).single
                as Map)[Keys.text];
        expect(secondText, 'elicitation:false,client:null,log:error');

        // Returning InputRequiredResult without elicitation capability fails
        // with -32021.
        harness.clientChannel.sink.add(
          _modernRequest(
            3,
            CallToolRequest.methodName,
            params: {Keys.name: 'greet'},
          ),
        );
        final refused = await wire.next;
        expect(refused[Keys.id], 3);
        expect(
          (refused[Keys.error] as Map)[Keys.code],
          McpErrorCodes.missingRequiredClientCapability,
        );

        releaseFirst.complete();
        // Drain any debug log emitted by request 1 before its response.
        Map<String, Object?> firstResponse;
        final logs = <String>[];
        while (true) {
          final frame = await wire.next;
          if (frame[Keys.id] == 1) {
            firstResponse = frame;
            break;
          }
          if (frame[Keys.method] == LoggingMessageNotification.methodName) {
            logs.add((frame[Keys.params] as Map)[Keys.data] as String);
          }
        }
        final firstText =
            (((firstResponse[Keys.result] as Map)[Keys.content] as List).single
                as Map)[Keys.text];
        expect(firstText, 'elicitation:true,client:first,log:debug');
        expect(logs, ['slow debug']);
      },
    );

    test('routes subscription notifications and rejects removed methods on '
        '2026-07-28 stdio', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final client = TestMCPClient();
      addTearDown(client.shutdown);
      final connection = client.connectServer(harness.clientChannel);

      await connection.initializeAcrossVersions(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );

      // Without open subscriptions, change notifications stay off the wire.
      harness.server.registerTool(
        Tool(name: 'early_tool', inputSchema: ObjectSchema()),
        (_) => CallToolResult(content: const []),
      );
      await pumpEventQueue();
      expect(
        harness.receivedMessages.where(
          (m) => m[Keys.method] == ToolListChangedNotification.methodName,
        ),
        isEmpty,
      );

      final sub1 = connection.listen(
        SubscriptionFilter(
          toolsListChanged: true,
          resourceSubscriptions: [_DualEraStdioServer.watchedUri],
        ),
      );
      final sub2 = connection.listen(
        SubscriptionFilter(toolsListChanged: true, promptsListChanged: true),
      );
      final sub1Events = <SubscriptionNotification>[];
      final sub2Events = <SubscriptionNotification>[];
      final l1 = sub1.notifications.listen(sub1Events.add);
      final l2 = sub2.notifications.listen(sub2Events.add);
      addTearDown(l1.cancel);
      addTearDown(l2.cancel);
      await Future.wait([sub1.acknowledged, sub2.acknowledged]);

      harness.server.registerTool(
        Tool(name: 'dynamic_tool', inputSchema: ObjectSchema()),
        (_) => CallToolResult(content: const []),
      );
      harness.server.updateResource(_DualEraStdioServer.watchedResource);
      await pumpEventQueue();

      expect(sub1Events.map((e) => e.method), [
        ToolListChangedNotification.methodName,
        ResourceUpdatedNotification.methodName,
      ]);
      expect(sub2Events.map((e) => e.method), [
        ToolListChangedNotification.methodName,
      ]);

      await sub1.close();
      harness.server.registerTool(
        Tool(name: 'after_close', inputSchema: ObjectSchema()),
        (_) => CallToolResult(content: const []),
      );
      await pumpEventQueue();
      expect(sub1Events, hasLength(2));
      expect(sub2Events, hasLength(2));

      // Removed methods return -32601 on 2026-07-28 stdio.
      for (final removed in [
        PingRequest.methodName,
        SetLevelRequest.methodName,
        SubscribeRequest.methodName,
        InitializeRequest.methodName,
      ]) {
        await expectLater(
          connection.sendRequest<Result?>(removed),
          throwsA(
            isA<RpcException>().having(
              (e) => e.code,
              'code',
              error_code.METHOD_NOT_FOUND,
            ),
          ),
        );
      }

      await sub2.close();
    });

    test('rejects unsupported versions and malformed envelopes without locking '
        'out legacy fallback', () async {
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final wire = StreamQueue(harness.clientChannel.stream);
      addTearDown(() => wire.cancel(immediate: true));

      harness.clientChannel.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.id: 1,
        Keys.method: DiscoverRequest.methodName,
        Keys.params: {
          Keys.meta: {
            Keys.protocolVersionMeta: '2099-01-01',
            Keys.clientCapabilitiesMeta: <String, Object?>{},
          },
        },
      });
      final unsupported = await wire.next;
      final unsupportedError = _error(unsupported);
      expect(
        unsupportedError[Keys.code],
        McpErrorCodes.unsupportedProtocolVersion,
      );
      expect(
        (unsupportedError[Keys.data] as Map)[Keys.supported],
        contains('2026-07-28'),
      );

      harness.clientChannel.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.id: 2,
        Keys.method: DiscoverRequest.methodName,
        Keys.params: <String, Object?>{},
      });
      final malformed = await wire.next;
      expect(_error(malformed)[Keys.code], error_code.INVALID_PARAMS);

      // Failed modern probes should not block legacy initialize.
      harness.clientChannel.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.id: 3,
        Keys.method: InitializeRequest.methodName,
        Keys.params: {
          Keys.protocolVersion: ProtocolVersion.lastLegacyVersion.versionString,
          Keys.capabilities: <String, Object?>{},
          Keys.clientInfo: {Keys.name: 'legacy', Keys.version: '1.0'},
        },
      });
      final legacyInit = await wire.next;
      expect(legacyInit[Keys.id], 3);
      expect(
        (legacyInit[Keys.result] as Map)[Keys.protocolVersion],
        ProtocolVersion.lastLegacyVersion.versionString,
      );
    });

    test(
      'serializes concurrent first requests behind async initialize',
      () async {
        final harness = _StdioHarness(_AsyncInitStdioServer.new);
        final initStarted = harness.server.initStarted;
        final finishInit = harness.server.finishInit;

        final wire = StreamQueue(harness.clientChannel.stream);
        addTearDown(() => wire.cancel(immediate: true));

        for (final id in [1, 2]) {
          harness.clientChannel.sink.add(
            _modernRequest(id, ListToolsRequest.methodName),
          );
        }
        await initStarted.future;
        finishInit.complete();

        final responses = [await wire.next, await wire.next];
        expect(responses.map((r) => r[Keys.id]), unorderedEquals([1, 2]));
        expect(harness.server.initCount, 1);
        for (final response in responses) {
          final tools = (response[Keys.result] as Map)[Keys.tools] as List;
          expect(tools, hasLength(1));
        }
      },
    );

    test(
      'rejects null request id, duplicate in-flight ids, and malformed nested '
      'envelope fields on 2026-07-28 stdio',
      () async {
        final harness = _StdioHarness(_DualEraStdioServer.new);
        final enteredSlow = Completer<void>();
        final releaseSlow = Completer<void>();
        harness.server.onSlowContext = () async {
          if (!enteredSlow.isCompleted) enteredSlow.complete();
          await releaseSlow.future;
        };

        final wire = StreamQueue(harness.clientChannel.stream);
        addTearDown(() => wire.cancel(immediate: true));

        // Transition to modern mode.
        harness.clientChannel.sink.add(
          _modernRequest(0, DiscoverRequest.methodName),
        );
        expect((await wire.next)[Keys.id], 0);

        // Reject `id: null` with -32600.
        harness.clientChannel.sink.add({
          Keys.jsonrpc: '2.0',
          Keys.id: null,
          Keys.method: PingRequest.methodName,
        });
        final nullIdReply = await wire.next;
        expect(nullIdReply[Keys.id], isNull);
        expect(_error(nullIdReply)[Keys.code], error_code.INVALID_REQUEST);

        // Malformed nested clientCapabilities / clientInfo returns -32602.
        harness.clientChannel.sink.add(
          _modernRequest(
            1,
            CallToolRequest.methodName,
            params: {Keys.name: 'greet'},
            capabilities: {'elicitation': true},
          ),
        );
        final badCap = await wire.next;
        expect(_error(badCap)[Keys.code], error_code.INVALID_PARAMS);

        harness.clientChannel.sink.add(
          _modernRequest(
            2,
            CallToolRequest.methodName,
            params: {Keys.name: 'greet'},
            clientInfo: {Keys.name: 'missing-version'},
          ),
        );
        final badInfo = await wire.next;
        expect(_error(badInfo)[Keys.code], error_code.INVALID_PARAMS);

        // Reject duplicate in-flight request IDs.
        harness.clientChannel.sink.add(
          _modernRequest(
            10,
            CallToolRequest.methodName,
            params: {Keys.name: 'slow_context'},
          ),
        );
        await enteredSlow.future;
        harness.clientChannel.sink.add(
          _modernRequest(10, DiscoverRequest.methodName),
        );
        final dupError = await wire.next;
        expect(dupError[Keys.id], 10);
        expect(_error(dupError)[Keys.code], error_code.INVALID_REQUEST);

        releaseSlow.complete();
        while (true) {
          final frame = await wire.next;
          if (frame[Keys.id] == 10) {
            expect(frame.containsKey(Keys.result), isTrue);
            break;
          }
        }
      },
    );

    test('ignores premature notifications/initialized and keeps initialize '
        'failures terminal', () async {
      // Premature `notifications/initialized` must not skip initialization.
      final harness = _StdioHarness(_DualEraStdioServer.new);
      final wire = StreamQueue(harness.clientChannel.stream);
      addTearDown(() => wire.cancel(immediate: true));

      harness.clientChannel.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.method: InitializedNotification.methodName,
      });
      harness.clientChannel.sink.add(
        _modernRequest(1, ListToolsRequest.methodName),
      );
      final toolsReply = await wire.next;
      expect(toolsReply[Keys.id], 1);
      final tools = (toolsReply[Keys.result] as Map)[Keys.tools] as List;
      expect(tools.map((t) => (t as Map)[Keys.name]), contains('greet'));

      // Sync or post-registration `initialize` failure stays terminal.
      for (final syncThrow in [true, false]) {
        final failing = _StdioHarness(
          (ch) => _FailingInitStdioServer(ch, syncThrow: syncThrow),
        );
        final failWire = StreamQueue(failing.clientChannel.stream);
        addTearDown(() => failWire.cancel(immediate: true));

        for (final id in [1, 2]) {
          failing.clientChannel.sink.add(
            _modernRequest(id, ListToolsRequest.methodName),
          );
          final err = await failWire.next;
          expect(err[Keys.id], id);
          expect(_error(err)[Keys.code], error_code.INTERNAL_ERROR);
        }
        expect(failing.server.initCalls, 1);

        // Legacy initialize is also rejected once locked into modern mode.
        failing.clientChannel.sink.add({
          Keys.jsonrpc: '2.0',
          Keys.id: 3,
          Keys.method: InitializeRequest.methodName,
          Keys.params: {
            Keys.protocolVersion:
                ProtocolVersion.lastLegacyVersion.versionString,
            Keys.capabilities: <String, Object?>{},
            Keys.clientInfo: {Keys.name: 'legacy', Keys.version: '1.0'},
          },
        });
        final legacyErr = await failWire.next;
        expect(_error(legacyErr)[Keys.code], error_code.METHOD_NOT_FOUND);
      }
    });

    test('drops requests cancelled while awaiting async initialize and blocks '
        'outgoing server requests', () async {
      final harness = _StdioHarness(_AsyncInitStdioServer.new);
      final wire = StreamQueue(harness.clientChannel.stream);
      addTearDown(() => wire.cancel(immediate: true));

      harness.clientChannel.sink.add(
        _modernRequest(
          1,
          SubscriptionsListenRequest.methodName,
          params: {
            Keys.notifications: SubscriptionFilter(toolsListChanged: true),
          },
        ),
      );
      harness.clientChannel.sink.add(
        _modernRequest(2, ListToolsRequest.methodName),
      );
      await harness.server.initStarted.future;

      // Cancel id 1 while it is still queued behind initialize().
      harness.clientChannel.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.method: CancelledNotification.methodName,
        Keys.params: {Keys.requestId: 1},
      });
      await pumpEventQueue();
      harness.server.finishInit.complete();

      final listReply = await wire.next;
      expect(listReply[Keys.id], 2);
      expect(
        harness.receivedMessages.where(
          (m) =>
              m[Keys.method] ==
              SubscriptionsAcknowledgedNotification.methodName,
        ),
        isEmpty,
      );

      // Outgoing server-to-client requests are blocked on 2026-07-28 stdio.
      await expectLater(
        harness.server.sendRequest<Result?>(PingRequest.methodName),
        throwsA(
          isA<RpcException>().having(
            (e) => e.code,
            'code',
            error_code.INTERNAL_ERROR,
          ),
        ),
      );
      expect(
        harness.receivedMessages.where(
          (m) => m[Keys.method] == PingRequest.methodName,
        ),
        isEmpty,
      );
    });

    test('allows opting out with supportRequestScoped: false and rejects '
        'setting loggingLevel inside 2026-07-28 handlers', () async {
      final optOut = _StdioHarness(
        (ch) => _DualEraStdioServer(ch, supportRequestScoped: false),
      );
      final client = TestMCPClient();
      addTearDown(client.shutdown);
      final conn = client.connectServer(optOut.clientChannel);
      final settled = await conn.initializeAcrossVersions(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      expect(settled.protocolVersion, ProtocolVersion.lastLegacyVersion);

      // Mutating loggingLevel inside a 2026-07-28 request handler throws.
      final modern = _StdioHarness(_DualEraStdioServer.new);
      final wire = StreamQueue(modern.clientChannel.stream);
      addTearDown(() => wire.cancel(immediate: true));
      modern.clientChannel.sink.add(
        _modernRequest(
          1,
          CallToolRequest.methodName,
          params: {Keys.name: 'mutate_log_level'},
        ),
      );
      final reply = await wire.next;
      final result = reply[Keys.result] as Map<String, Object?>;
      expect(result[Keys.isError], isTrue);
      expect(
        ((result[Keys.content] as List).single as Map)[Keys.text],
        contains('loggingLevel'),
      );
    });
  });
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

Map<String, Object?> _modernRequest(
  int id,
  String method, {
  Map<String, Object?>? params,
  Map<String, Object?>? capabilities,
  Map<String, Object?>? clientInfo,
  String? logLevel,
}) => {
  Keys.jsonrpc: '2.0',
  Keys.id: id,
  Keys.method: method,
  Keys.params: {
    ...?params,
    Keys.meta: {
      Keys.protocolVersionMeta: '2026-07-28',
      Keys.clientCapabilitiesMeta: capabilities ?? <String, Object?>{},
      if (clientInfo != null) Keys.clientInfoMeta: clientInfo,
      if (logLevel != null) Keys.logLevelMeta: logLevel,
    },
  },
};

Map<String, Object?> _error(Object? response) =>
    ((response as Map)[Keys.error] as Map).cast<String, Object?>();

final class _StdioHarness<S extends MCPServer> {
  _StdioHarness(S Function(StreamChannel<Map<String, Object?>>) createServer) {
    final c2s = StreamController<List<int>>();
    final s2c = StreamController<List<int>>();
    server = createServer(stdioChannel(input: c2s.stream, output: s2c.sink));
    clientChannel = stdioChannel(input: s2c.stream, output: c2s.sink)
        .transformStream(
          StreamTransformer.fromHandlers(
            handleData: (message, sink) {
              receivedMessages.add(message);
              sink.add(message);
            },
          ),
        )
        .transformSink(
          StreamSinkTransformer.fromHandlers(
            handleData: (message, sink) {
              sentMessages.add(message);
              sink.add(message);
            },
          ),
        );
    addTearDown(() async {
      await server.shutdown();
      await c2s.close();
      await s2c.close();
    });
  }

  late final S server;
  late final StreamChannel<Map<String, Object?>> clientChannel;
  final sentMessages = <Map<String, Object?>>[];
  final receivedMessages = <Map<String, Object?>>[];
}

final class _ElicitingTestClient extends MCPClient with ElicitationFormSupport {
  _ElicitingTestClient()
    : super(Implementation(name: 'test client', version: '0.1.0'));

  int elicitationCalls = 0;

  @override
  FutureOr<ElicitResult> handleElicitation(
    ElicitRequest request,
    ServerConnection connection,
  ) {
    elicitationCalls++;
    return ElicitResult(
      action: ElicitationAction.accept,
      content: {'name': 'world'},
    );
  }
}

final class _DualEraStdioServer extends MCPServer
    with
        LoggingSupport,
        ToolsSupport,
        ResourcesSupport,
        PromptsSupport,
        SubscriptionsSupport {
  _DualEraStdioServer(super.channel, {super.supportRequestScoped = true})
    : super.fromStreamChannel(
        implementation: Implementation(
          name: 'dual-era stdio server',
          version: '0.1.0',
        ),
      );

  static const watchedUri = 'file:///watched.txt';
  static final watchedResource = Resource(name: 'watched', uri: watchedUri);

  int _callCount = 0;
  Future<void> Function()? onSlowContext;

  @override
  Duration get resourceUpdateThrottleDelay => Duration.zero;

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    registerTool(Tool(name: 'echo_state', inputSchema: ObjectSchema()), (_) {
      _callCount++;
      return CallToolResult(content: [Content.text(text: 'count:$_callCount')]);
    });
    registerTool(Tool(name: 'greet', inputSchema: ObjectSchema()), (request) {
      if (request.elicitResult('name') case final answer?) {
        final name = answer.content?['name'];
        return CallToolResult(content: [Content.text(text: 'Hello, $name!')]);
      }
      return InputRequiredResult(
        inputRequests: {
          'name': InputRequest.elicit(
            ElicitRequest.form(
              message: 'Name?',
              requestedSchema: Schema.object(
                properties: {'name': Schema.string()},
                required: ['name'],
              ),
            ),
          ),
        },
      );
    });
    registerTool(Tool(name: 'slow_context', inputSchema: ObjectSchema()), (
      _,
    ) async {
      await onSlowContext?.call();
      log(LoggingLevel.debug, 'slow debug');
      return CallToolResult(content: [Content.text(text: _contextSummary())]);
    });
    registerTool(
      Tool(name: 'fast_context', inputSchema: ObjectSchema()),
      (_) => CallToolResult(content: [Content.text(text: _contextSummary())]),
    );
    registerTool(Tool(name: 'mutate_log_level', inputSchema: ObjectSchema()), (
      _,
    ) {
      loggingLevel = LoggingLevel.debug;
      return CallToolResult(content: const []);
    });
    addResource(watchedResource, (_) => ReadResourceResult(contents: const []));
    return super.initialize(initialization);
  }

  String _contextSummary() =>
      'elicitation:${clientCapabilities.elicitation != null},'
      'client:${clientInfo?.name},'
      'log:${loggingLevel?.name}';
}

final class _FailingInitStdioServer extends MCPServer with ToolsSupport {
  _FailingInitStdioServer(super.channel, {required this.syncThrow})
    : super.fromStreamChannel(
        implementation: Implementation(
          name: 'failing init server',
          version: '0.1.0',
        ),
      );

  final bool syncThrow;
  int initCalls = 0;

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    initCalls++;
    if (syncThrow) {
      throw StateError('sync init failure');
    }
    return () async {
      await super.initialize(initialization);
      registerTool(
        Tool(name: 'partial', inputSchema: ObjectSchema()),
        (_) => CallToolResult(content: const []),
      );
      throw StateError('async post-register failure');
    }();
  }
}

final class _AsyncInitStdioServer extends MCPServer with ToolsSupport {
  _AsyncInitStdioServer(super.channel)
    : super.fromStreamChannel(
        implementation: Implementation(
          name: 'async init server',
          version: '0.1.0',
        ),
      );

  final initStarted = Completer<void>();
  final finishInit = Completer<void>();
  int initCount = 0;

  @override
  Future<void> initialize(MCPServerInitialization initialization) async {
    initCount++;
    if (!initStarted.isCompleted) initStarted.complete();
    await finishInit.future;
    registerTool(
      Tool(name: 'ready_tool', inputSchema: ObjectSchema()),
      (_) => CallToolResult(content: const []),
    );
    await super.initialize(initialization);
  }
}
