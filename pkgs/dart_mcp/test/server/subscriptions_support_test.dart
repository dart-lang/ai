// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/src/utils/constants.dart';
import 'package:json_rpc_2/error_code.dart' as error_code;
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

/// A server on a connection which is not request scoped, the shape a stdio
/// transport for this revision has.
base class _SubscribingServer extends MCPServer
    with ResourcesSupport, SubscriptionsSupport {
  _SubscribingServer(super.channel)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'test server', version: '0.1.0'),
      );
}

/// Reads incoming protocol messages without registering another handler.
final class _IncomingMessageSink implements Sink<String> {
  _IncomingMessageSink(this.onMessage);

  final void Function(Map<String, Object?>) onMessage;

  @override
  void add(String data) {
    if (!data.startsWith('<<<')) return;
    final jsonStart = data.indexOf('{');
    if (jsonStart < 0) return;
    onMessage((jsonDecode(data.substring(jsonStart)) as Map).cast());
  }

  @override
  void close() {}
}

void main() {
  late TestEnvironment<TestMCPClient, _SubscribingServer> environment;
  final acknowledgements = <SubscriptionsAcknowledgedNotification>[];

  setUp(() async {
    acknowledgements.clear();
    environment = TestEnvironment(
      TestMCPClient(),
      _SubscribingServer.new,
      protocolLogSink: _IncomingMessageSink((message) {
        if (message[Keys.method] !=
            SubscriptionsAcknowledgedNotification.methodName) {
          return;
        }
        acknowledgements.add(
          SubscriptionsAcknowledgedNotification.fromMap(
            (message[Keys.params] as Map).cast<String, Object?>(),
          ),
        );
      }),
    );
    // The 2026-07-28 revision took the `initialize` handshake out, so a
    // transport for it hands the server its context directly.
    await environment.server.initialize(
      MCPServerInitialization(
        protocolVersion: ProtocolVersion.v2026_07_28,
        clientCapabilities: environment.client.capabilities,
      ),
    );
    environment.server.handleInitialized();
  });

  /// Opens a subscription over the connection.
  Future<SubscriptionsListenResult> listen({
    SubscriptionFilter? notifications,
  }) => environment.serverConnection.sendRequest(
    SubscriptionsListenRequest.methodName,
    request: SubscriptionsListenRequest(
      notifications:
          notifications ?? SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    ),
  );

  test(
    'stamps the request id on the acknowledgement and holds until shutdown',
    () async {
      final listening = listen();
      var completed = false;
      unawaited(listening.then((_) => completed = true));
      await pumpEventQueue(times: 20);

      expect(acknowledgements, hasLength(1));
      final subscriptionId =
          acknowledgements.single.meta[Keys.subscriptionIdMeta];
      expect(
        subscriptionId,
        isNotNull,
        reason: 'the mixin stamps the request id without transport help',
      );
      expect(
        completed,
        isFalse,
        reason: 'the listen request stays open until shutdown',
      );

      unawaited(environment.server.shutdown());
      expect(
        (await listening.timeout(const Duration(seconds: 5))).subscriptionId,
        subscriptionId,
      );
      expect(completed, isTrue);
    },
  );

  test('refuses a call without an active incoming request id', () async {
    await expectLater(
      () => environment.server.handleSubscriptionsListen(
        SubscriptionsListenRequest(
          notifications: SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithRequestEnvelope(
            protocolVersion: ProtocolVersion.v2026_07_28,
            capabilities: environment.client.capabilities,
          ),
        ),
      ),
      throwsA(
        isA<RpcException>()
            .having((e) => e.code, 'code', error_code.INVALID_REQUEST)
            .having((e) => e.data, 'data', isNot(contains('stack'))),
      ),
    );
    expect(
      acknowledgements,
      isEmpty,
      reason: 'a refused request opens nothing',
    );
  });

  test('arms an acknowledged resource subscription', () async {
    final watched = Resource(name: 'watched', uri: 'file:///a');
    final ignored = Resource(name: 'ignored', uri: 'file:///b');
    for (final resource in [watched, ignored]) {
      environment.server.addResource(
        resource,
        (_) => ReadResourceResult(contents: const []),
      );
    }
    final updated = <String>[];
    final updates = environment.serverConnection.resourceUpdated.listen(
      (notification) => updated.add(notification.uri),
    );
    addTearDown(updates.cancel);

    final listening = listen(
      notifications: SubscriptionFilter(resourceSubscriptions: [watched.uri]),
    );
    await pumpEventQueue();
    final subscriptionId =
        acknowledgements.single.meta[Keys.subscriptionIdMeta];
    expect(acknowledgements.single.notifications?.resourceSubscriptions, [
      watched.uri,
    ]);

    environment.server.updateResource(ignored);
    environment.server.updateResource(watched);
    await pumpEventQueue();
    expect(updated, [
      watched.uri,
    ], reason: 'a resource the acknowledged filter leaves out sends nothing');

    await environment.server.shutdown();
    expect((await listening).subscriptionId, subscriptionId);
  });

  test('rejects a malformed filter', () async {
    await expectLater(
      environment.serverConnection.sendRequest(
        SubscriptionsListenRequest.methodName,
        request: SubscriptionsListenRequest.fromMap(<String, Object?>{
          Keys.notifications: 42,
        }),
      ),
      throwsA(
        isA<RpcException>().having(
          (e) => e.code,
          'code',
          error_code.INVALID_PARAMS,
        ),
      ),
    );
  });

  test(
    'refuses a duplicate subscription id and keeps the first open',
    () async {
      final toServer = StreamController<Map<String, Object?>>();
      final fromServer = StreamController<Map<String, Object?>>();
      addTearDown(toServer.close);
      addTearDown(fromServer.close);

      final server = _SubscribingServer(
        StreamChannel.withCloseGuarantee(toServer.stream, fromServer.sink),
      );
      addTearDown(server.shutdown);
      await server.initialize(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: ClientCapabilities(),
        ),
      );
      server.handleInitialized();

      final sent = <Map<String, Object?>>[];
      final sub = fromServer.stream.listen(sent.add);
      addTearDown(sub.cancel);

      Map<String, Object?> listenRequest() => {
        Keys.jsonrpc: '2.0',
        Keys.id: 'dup',
        Keys.method: SubscriptionsListenRequest.methodName,
        Keys.params: SubscriptionsListenRequest(
          notifications: SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithRequestEnvelope(
            protocolVersion: ProtocolVersion.v2026_07_28,
            capabilities: ClientCapabilities(),
          ),
        ),
      };

      toServer.add(listenRequest());
      await pumpEventQueue();
      expect(
        sent.where(
          (m) =>
              m[Keys.method] ==
              SubscriptionsAcknowledgedNotification.methodName,
        ),
        hasLength(1),
      );

      toServer.add(listenRequest());
      await pumpEventQueue();
      final errorResponse = sent.firstWhere((m) => m.containsKey(Keys.error));
      expect(
        (errorResponse[Keys.error] as Map)[Keys.code],
        error_code.INVALID_REQUEST,
      );

      await server.shutdown();
      final resultResponse = sent.firstWhere((m) => m.containsKey(Keys.result));
      expect(
        ((resultResponse[Keys.result] as Map)[Keys.meta] as Map)[Keys
            .subscriptionIdMeta],
        'dup',
      );
    },
  );
}
