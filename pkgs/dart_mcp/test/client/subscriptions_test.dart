// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:async/async.dart' show StreamSinkTransformer;
import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/src/shared.dart';
import 'package:dart_mcp/src/utils/constants.dart';
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

/// A server on a connection that is not request scoped, the shape a stdio
/// transport for this revision has.
base class _SubscribingServer extends MCPServer
    with ToolsSupport, PromptsSupport, SubscriptionsSupport {
  _SubscribingServer(super.channel)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'test server', version: '0.1.0'),
      );
}

base class _ResourceSubscribingServer extends MCPServer
    with ResourcesSupport, SubscriptionsSupport {
  _ResourceSubscribingServer(super.channel)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'test server', version: '0.1.0'),
      );
}

/// A server that sends custom `subscriptions/acknowledged` notifications and
/// holds the listen request open until [shutdown].
base class _CustomAckServer extends MCPServer with SubscriptionsSupport {
  _CustomAckServer(super.channel, this._buildAcks)
    : super.fromStreamChannel(
        implementation: Implementation(
          name: 'custom ack server',
          version: '0.1.0',
        ),
      );

  final List<SubscriptionsAcknowledgedNotification> Function(RequestId id)
  _buildAcks;

  /// Ends the subscription this server holds open.
  final _subscriptionEnd = Completer<void>();

  @override
  Future<SubscriptionsListenResult> handleSubscriptionsListen(
    SubscriptionsListenRequest request,
  ) async {
    final subscriptionId = nextSubscriptionId!;
    nextSubscriptionId = null;
    for (final ack in _buildAcks(subscriptionId)) {
      sendNotification(SubscriptionsAcknowledgedNotification.methodName, ack);
    }
    await _subscriptionEnd.future;
    return SubscriptionsListenResult(
      meta: MetaWithSubscriptionId(subscriptionId: subscriptionId),
    );
  }

  /// Ends the held subscription before closing the connection, so its request
  /// still gets the response a server tearing a subscription down sends.
  @override
  Future<void> shutdown() async {
    if (!_subscriptionEnd.isCompleted) {
      _subscriptionEnd.complete();
      // `package:json_rpc_2` writes the response in a microtask once the
      // handler returns, and drops it once the connection is closed.
      await Future<void>.delayed(Duration.zero);
    }
    await super.shutdown();
  }
}

/// A legacy server recording the `resources/subscribe` and
/// `resources/unsubscribe` requests it gets.
base class _LegacyServer extends TestMCPServer {
  _LegacyServer(super.channel) {
    registerRequestHandler(SubscribeRequest.methodName, (
      SubscribeRequest request,
    ) {
      if (request.uri == refusedUri) {
        throw ArgumentError('Unknown resource ${request.uri}.');
      }
      subscribed.add(request.uri);
      requests.add((SubscribeRequest.methodName, request.uri));
      return EmptyResult();
    });
    registerRequestHandler(UnsubscribeRequest.methodName, (
      UnsubscribeRequest request,
    ) {
      unsubscribed.add(request.uri);
      requests.add((UnsubscribeRequest.methodName, request.uri));
      if (request.uri == stuckUri) {
        throw ArgumentError('Cannot unsubscribe from ${request.uri}.');
      }
      return EmptyResult();
    });
  }

  /// The URI this server refuses to subscribe to.
  static const refusedUri = 'file:///missing.txt';

  /// The URI this server refuses to unsubscribe from.
  static const stuckUri = 'file:///stuck.txt';

  final subscribed = <String>[];
  final unsubscribed = <String>[];

  /// The method and URI of each request it handled, in order.
  final requests = <(String, String)>[];
}

/// Collects the protocol log lines a [TestEnvironment] writes.
class _LogSink implements Sink<String> {
  void Function(String data)? onAdd;
  final lines = <String>[];

  @override
  void add(String data) {
    lines.add(data);
    onAdd?.call(data);
  }

  @override
  void close() {}
}

final class _ControlledCancellationChannel
    extends DelegatingStreamChannel<Map<String, Object?>>
    implements RequestCancellation {
  _ControlledCancellationChannel(super.channel, this.onCancel);

  final void Function(RequestId id) onCancel;

  @override
  Future<void> cancelRequest(RequestId requestId) async => onCancel(requestId);
}

/// A channel that deliberately drops sink transformations.
final class _IgnoringSinkTransformsChannel
    extends DelegatingStreamChannel<Map<String, Object?>> {
  _IgnoringSinkTransformsChannel(super.channel);

  @override
  StreamChannel<Map<String, Object?>> transformSink(
    StreamSinkTransformer<Map<String, Object?>, Map<String, Object?>>
    transformer,
  ) => this;
}

/// Wraps a server [channel] so that each `resources/subscribe` response is
/// followed, before anything else, by a resource update for its URI and a tool
/// list change.
StreamChannel<Map<String, Object?>> _notifyingAfterSubscribe(
  StreamChannel<Map<String, Object?>> channel,
) {
  final subscribeUris = <Object?, Object?>{};
  return channel
      .transformStream(
        StreamTransformer.fromHandlers(
          handleData: (message, sink) {
            if (message[Keys.method] == SubscribeRequest.methodName) {
              final params = message[Keys.params] as Map<String, Object?>;
              subscribeUris[message[Keys.id]] = params[Keys.uri];
            }
            sink.add(message);
          },
        ),
      )
      .transformSink(
        StreamSinkTransformer.fromHandlers(
          handleData: (message, sink) {
            sink.add(message);
            if (!message.containsKey(Keys.result)) return;
            final id = message[Keys.id];
            if (!subscribeUris.containsKey(id)) return;
            sink
              ..add({
                Keys.jsonrpc: '2.0',
                Keys.method: ResourceUpdatedNotification.methodName,
                Keys.params: {Keys.uri: subscribeUris.remove(id)},
              })
              ..add({
                Keys.jsonrpc: '2.0',
                Keys.method: ToolListChangedNotification.methodName,
              });
          },
        ),
      );
}

/// Wraps a server [channel] so that the `resources/subscribe` response for
/// [later] waits until the one for [first] has gone out, followed by a
/// resource update for [first].
StreamChannel<Map<String, Object?>> _updatingBeforeLaterSubscribe(
  StreamChannel<Map<String, Object?>> channel, {
  required String first,
  required String later,
}) {
  final subscribeUris = <Object?, Object?>{};
  var updateSent = false;
  Map<String, Object?>? heldResponse;
  return channel
      .transformStream(
        StreamTransformer.fromHandlers(
          handleData: (message, sink) {
            if (message[Keys.method] == SubscribeRequest.methodName) {
              final params = message[Keys.params] as Map<String, Object?>;
              subscribeUris[message[Keys.id]] = params[Keys.uri];
            }
            sink.add(message);
          },
        ),
      )
      .transformSink(
        StreamSinkTransformer.fromHandlers(
          handleData: (message, sink) {
            final uri =
                message.containsKey(Keys.result)
                    ? subscribeUris[message[Keys.id]]
                    : null;
            if (uri == later && !updateSent) {
              heldResponse = message;
              return;
            }
            sink.add(message);
            if (uri != first) return;
            sink.add({
              Keys.jsonrpc: '2.0',
              Keys.method: ResourceUpdatedNotification.methodName,
              Keys.params: {Keys.uri: first},
            });
            updateSent = true;
            if (heldResponse case final response?) sink.add(response);
          },
        ),
      );
}

/// Exposes request-result completion to lifecycle tests.
final class _InspectingServerConnection extends ServerConnection {
  _InspectingServerConnection(super.channel, {super.protocolLogSink})
    : super.fromStreamChannel();

  final pendingResults = <RequestId, Future<void>>{};

  @override
  ({RequestId id, Future<T> result, Future<void> sent})
  sendRequestWithId<T extends Result?>(String methodName, {Request? request}) {
    final sent = super.sendRequestWithId<T>(methodName, request: request);
    pendingResults[sent.id] = sent.result.then<void>((_) {});
    return sent;
  }

  void sendPingWithId() =>
      sendRequestWithId<EmptyResult>(PingRequest.methodName);

  Future<EmptyResult> sendPendingPing() =>
      sendRequest<EmptyResult>(PingRequest.methodName);
}

void main() {
  late TestEnvironment<TestMCPClient, _SubscribingServer> environment;
  late _LogSink protocolLog;

  setUp(() async {
    protocolLog = _LogSink();
    environment = TestEnvironment(
      TestMCPClient(),
      _SubscribingServer.new,
      protocolLogSink: protocolLog,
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

  /// Opens a subscription for [notifications] and names it on the server the
  /// way a transport serving this method does.
  ///
  /// `listen` returns before the request reaches the server, so the ID it went
  /// out under is there to name the subscription by.
  Subscription listen([SubscriptionFilter? notifications]) {
    final subscription = environment.serverConnection.listen(
      notifications ?? SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    );
    environment.server.nextSubscriptionId = subscription.id;
    return subscription;
  }

  /// Sends a tools-list change from the server under [subscriptionId], as
  /// a server stamps every message it sends on a subscription.
  void notifyToolsListChanged(RequestId subscriptionId) =>
      environment.server.sendNotification(
        ToolListChangedNotification.methodName,
        ToolListChangedNotification(
          meta: MetaWithSubscriptionId(subscriptionId: subscriptionId),
        ),
      );

  /// The subscription ID on [notification], read off its raw metadata.
  Object? subscriptionIdOf(SubscriptionNotification notification) {
    final meta = (notification.params as Map<String, Object?>)[Keys.meta];
    return (meta as Map<String, Object?>)[Keys.subscriptionIdMeta];
  }

  test(
    'the ID names the JSON-RPC request the subscription went out on',
    () async {
      final subscription = listen();
      await subscription.acknowledged.timeout(const Duration(seconds: 5));

      final sent = protocolLog.lines.singleWhere(
        (line) =>
            line.startsWith('>>>') &&
            line.contains(SubscriptionsListenRequest.methodName),
      );
      expect(
        sent,
        contains('"id":${subscription.id}'),
        reason: 'the handle reports the ID the request was written with',
      );
      final message =
          jsonDecode(sent.substring(sent.indexOf('{'))) as Map<String, Object?>;
      expect((message[Keys.params] as Map<String, Object?>)[Keys.meta], {
        Keys.protocolVersionMeta: '2026-07-28',
        Keys.clientCapabilitiesMeta: <String, Object?>{},
      });
    },
  );

  test('reports the filter the server acknowledged', () async {
    final subscription = listen();
    final acknowledged = await subscription.acknowledged.timeout(
      const Duration(seconds: 5),
    );
    expect(acknowledged.toolsListChanged, isTrue);
    expect(
      acknowledged.resourcesListChanged,
      isNull,
      reason: 'a type the server does not support is left out, not sent false',
    );
  });

  test(
    'records the subscription before a synchronous ack and change',
    () async {
      final controller = StreamChannelController<Map<String, Object?>>(
        sync: true,
      );
      final client = TestMCPClient();
      final connection = client.connectServer(controller.foreign);
      addTearDown(client.shutdown);
      late RequestId requestId;
      controller.local.stream.listen((message) {
        if (message[Keys.method] != SubscriptionsListenRequest.methodName) {
          return;
        }
        requestId = RequestId(message[Keys.id]!);
        controller.local.sink.add({
          Keys.jsonrpc: '2.0',
          Keys.method: SubscriptionsAcknowledgedNotification.methodName,
          Keys.params: SubscriptionsAcknowledgedNotification(
            notifications: SubscriptionFilter(toolsListChanged: true),
            meta: MetaWithSubscriptionId(subscriptionId: requestId),
          ),
        });
        for (var sequence = 0; sequence < 20; sequence++) {
          controller.local.sink.add({
            Keys.jsonrpc: '2.0',
            Keys.method: ToolListChangedNotification.methodName,
            Keys.params: ToolListChangedNotification.fromMap({
              Keys.meta: MetaWithSubscriptionId(subscriptionId: requestId),
              'sequence': sequence,
            }),
          });
        }
        controller.local.sink.add({
          Keys.jsonrpc: '2.0',
          Keys.id: requestId,
          Keys.result: SubscriptionsListenResult(
            meta: MetaWithSubscriptionId(subscriptionId: requestId),
          ),
        });
      });

      final subscription = connection.listen(
        SubscriptionFilter(toolsListChanged: true),
        meta: MetaWithRequestEnvelope(
          protocolVersion: ProtocolVersion.v2026_07_28,
          capabilities: client.capabilities,
        ),
      );
      final notifications = subscription.notifications.toList();

      expect((await subscription.acknowledged).toolsListChanged, isTrue);
      await subscription.done;
      final received = await notifications;
      expect(received, hasLength(20));
      expect(
        received.map((notification) => notification.method),
        everyElement(ToolListChangedNotification.methodName),
      );
      expect(
        received.map(
          (notification) =>
              (notification.params as Map<String, Object?>)['sequence'],
        ),
        orderedEquals(List<int>.generate(20, (index) => index)),
      );
    },
  );

  test('reports a deferred send failure on every observable end', () async {
    final failure = StateError('listen write failed');
    protocolLog.onAdd = (line) {
      if (line.startsWith('>>>') &&
          line.contains(SubscriptionsListenRequest.methodName)) {
        throw failure;
      }
    };

    final subscription = listen();
    final notificationEnd = expectLater(
      subscription.notifications,
      emitsInOrder([emitsError(same(failure)), emitsDone]),
    );

    await expectLater(
      subscription.acknowledged.timeout(const Duration(seconds: 5)),
      throwsA(same(failure)),
    );
    await expectLater(
      subscription.done.timeout(const Duration(seconds: 5)),
      throwsA(same(failure)),
    );
    await notificationEnd;
  });

  test('clears the pending result after a deferred send failure', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    final failure = StateError('listen write failed');
    final log = _LogSink()..onAdd = (_) => throw failure;
    final connection = _InspectingServerConnection(
      controller.foreign,
      protocolLogSink: log,
    );
    addTearDown(connection.shutdown);

    final subscription = connection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    );
    final pendingResult = connection.pendingResults[subscription.id]!;

    await expectLater(
      subscription.done.timeout(const Duration(seconds: 5)),
      throwsA(same(failure)),
    );
    await expectLater(
      pendingResult.timeout(const Duration(seconds: 5)),
      completes,
    );
    expect(connection.isActive, isTrue);
  });

  test('closes the connection when request ID capture fails', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    final messages = controller.local.stream.take(2).toList();
    final connection = _InspectingServerConnection(
      _IgnoringSinkTransformsChannel(controller.foreign),
    );
    addTearDown(connection.shutdown);
    final pendingRequest = expectLater(
      connection.sendPendingPing(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'The client closed with pending request "ping".',
        ),
      ),
    );

    expect(
      connection.sendPingWithId,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Encoding "ping" recorded no JSON-RPC ID.',
        ),
      ),
    );

    await pendingRequest;
    expect(
      (await messages).map((message) => message[Keys.method]),
      everyElement(PingRequest.methodName),
    );
    await connection.done.timeout(const Duration(seconds: 5));
    expect(connection.isActive, isFalse);
  });

  test('keeps the listen ID when logging sends a nested request', () async {
    var sentPing = false;
    protocolLog.onAdd = (line) {
      if (sentPing ||
          !line.startsWith('>>>') ||
          !line.contains(SubscriptionsListenRequest.methodName)) {
        return;
      }
      sentPing = true;
      unawaited(environment.serverConnection.ping());
    };

    final subscription = listen();
    await subscription.acknowledged.timeout(const Duration(seconds: 5));
    final requests =
        protocolLog.lines
            .where((line) => line.startsWith('>>>') && line.contains('"id"'))
            .map(
              (line) =>
                  jsonDecode(line.substring(line.indexOf('{')))
                      as Map<String, Object?>,
            )
            .toList();
    final listenRequest = requests.singleWhere(
      (request) =>
          request[Keys.method] == SubscriptionsListenRequest.methodName,
    );
    final pingRequest = requests.singleWhere(
      (request) => request[Keys.method] == PingRequest.methodName,
    );

    expect(subscription.id, listenRequest[Keys.id]);
    expect(subscription.id, isNot(pingRequest[Keys.id]));
  });

  test('keeps both IDs when logging opens a nested listen', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    final requests = <Map<String, Object?>>[];
    controller.local.stream.listen((message) {
      if (message[Keys.method] != SubscriptionsListenRequest.methodName) return;
      requests.add(message);
      final id = RequestId(message[Keys.id]!);
      controller.local.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.method: SubscriptionsAcknowledgedNotification.methodName,
        Keys.params: SubscriptionsAcknowledgedNotification(
          notifications: SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithSubscriptionId(subscriptionId: id),
        ),
      });
    });
    final log = _LogSink();
    final client = TestMCPClient();
    final connection = client.connectServer(
      controller.foreign,
      protocolLogSink: log,
    );
    addTearDown(client.shutdown);
    late Subscription nested;
    final nestedOpened = Completer<void>();
    log.onAdd = (line) {
      if (nestedOpened.isCompleted ||
          !line.startsWith('>>>') ||
          !line.contains(SubscriptionsListenRequest.methodName)) {
        return;
      }
      nested = connection.listen(
        SubscriptionFilter(toolsListChanged: true),
        meta: MetaWithRequestEnvelope(
          protocolVersion: ProtocolVersion.v2026_07_28,
          capabilities: client.capabilities,
        ),
      );
      nestedOpened.complete();
    };

    final first = connection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: client.capabilities,
      ),
    );
    await nestedOpened.future;
    await Future.wait([first.acknowledged, nested.acknowledged]);

    expect(requests, hasLength(2));
    expect(requests.map((request) => RequestId(request[Keys.id]!)), {
      first.id,
      nested.id,
    });
    expect(first.id, isNot(nested.id));

    for (final subscription in [first, nested]) {
      controller.local.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.id: subscription.id,
        Keys.result: SubscriptionsListenResult(
          meta: MetaWithSubscriptionId(subscriptionId: subscription.id!),
        ),
      });
      await subscription.done;
    }
  });

  test(
    'keeps a reverse request ID separate and drops a change before ack',
    () async {
      final controller = StreamChannelController<Map<String, Object?>>(
        sync: true,
      );
      final reverseResponse = Completer<Map<String, Object?>>();
      controller.local.stream.listen((message) {
        if (message[Keys.method] != SubscriptionsListenRequest.methodName) {
          if (!message.containsKey(Keys.method)) {
            reverseResponse.complete(message);
          }
          return;
        }
        final id = RequestId(message[Keys.id]!);
        controller.local.sink
          ..add({
            Keys.jsonrpc: '2.0',
            Keys.id: id,
            Keys.method: PingRequest.methodName,
          })
          ..add({
            Keys.jsonrpc: '2.0',
            Keys.method: ToolListChangedNotification.methodName,
            Keys.params: ToolListChangedNotification.fromMap({
              Keys.meta: MetaWithSubscriptionId(subscriptionId: id),
              'phase': 'before',
            }),
          })
          ..add({
            Keys.jsonrpc: '2.0',
            Keys.method: SubscriptionsAcknowledgedNotification.methodName,
            Keys.params: SubscriptionsAcknowledgedNotification(
              notifications: SubscriptionFilter(toolsListChanged: true),
              meta: MetaWithSubscriptionId(subscriptionId: id),
            ),
          })
          ..add({
            Keys.jsonrpc: '2.0',
            Keys.method: ToolListChangedNotification.methodName,
            Keys.params: ToolListChangedNotification.fromMap({
              Keys.meta: MetaWithSubscriptionId(subscriptionId: id),
              'phase': 'after',
            }),
          })
          ..add({
            Keys.jsonrpc: '2.0',
            Keys.id: id,
            Keys.result: SubscriptionsListenResult(
              meta: MetaWithSubscriptionId(subscriptionId: id),
            ),
          });
      });
      final client = TestMCPClient();
      final connection = client.connectServer(controller.foreign);
      addTearDown(client.shutdown);

      final subscription = connection.listen(
        SubscriptionFilter(toolsListChanged: true),
        meta: MetaWithRequestEnvelope(
          protocolVersion: ProtocolVersion.v2026_07_28,
          capabilities: client.capabilities,
        ),
      );
      final events = subscription.notifications.toList();

      await subscription.done;
      expect(await reverseResponse.future.timeout(const Duration(seconds: 5)), {
        Keys.jsonrpc: '2.0',
        Keys.id: subscription.id,
        Keys.result: <String, Object?>{},
      });
      expect(
        (await events).map(
          (event) => (event.params as Map<String, Object?>)['phase'],
        ),
        ['after'],
      );
    },
  );

  test('server cancellation before ack ends and cleans the request', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    controller.local.stream.listen((message) {
      final id = RequestId(message[Keys.id]!);
      if (message[Keys.method] == PingRequest.methodName) {
        // A real transport never replies inside the write: json_rpc_2 writes
        // a request before registering it, so a reply delivered synchronously
        // here on this sync channel would arrive before that registration and
        // be dropped.
        scheduleMicrotask(
          () => controller.local.sink.add({
            Keys.jsonrpc: '2.0',
            Keys.id: id,
            Keys.result: <String, Object?>{},
          }),
        );
        return;
      }
      if (message[Keys.method] != SubscriptionsListenRequest.methodName) return;
      controller.local.sink
        ..add({
          Keys.jsonrpc: '2.0',
          Keys.method: CancelledNotification.methodName,
          Keys.params: CancelledNotification(requestId: id),
        })
        ..add({
          Keys.jsonrpc: '2.0',
          Keys.method: SubscriptionsAcknowledgedNotification.methodName,
          Keys.params: SubscriptionsAcknowledgedNotification(
            notifications: SubscriptionFilter(toolsListChanged: true),
            meta: MetaWithSubscriptionId(subscriptionId: id),
          ),
        })
        ..add({
          Keys.jsonrpc: '2.0',
          Keys.method: ToolListChangedNotification.methodName,
          Keys.params: ToolListChangedNotification(
            meta: MetaWithSubscriptionId(subscriptionId: id),
          ),
        })
        ..add({
          Keys.jsonrpc: '2.0',
          Keys.id: id,
          Keys.result: SubscriptionsListenResult(
            meta: MetaWithSubscriptionId(subscriptionId: id),
          ),
        });
    });
    final connection = _InspectingServerConnection(controller.foreign);
    addTearDown(connection.shutdown);

    final subscription = connection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    );
    final events = subscription.notifications.toList();

    await subscription.done.timeout(const Duration(seconds: 5));
    await expectLater(
      subscription.acknowledged,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Closed before acknowledgement.',
        ),
      ),
    );
    expect(await events, isEmpty);
    await expectLater(connection.pendingResults[subscription.id]!, completes);
    expect(await connection.ping(timeout: const Duration(seconds: 30)), isTrue);
  });

  test('server cancellation ends only its acknowledged subscription', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    final pingRequest = Completer<Map<String, Object?>>();
    controller.local.stream.listen((message) {
      if (message[Keys.method] == PingRequest.methodName) {
        pingRequest.complete(message);
        return;
      }
      if (message[Keys.method] != SubscriptionsListenRequest.methodName) return;
      final id = RequestId(message[Keys.id]!);
      controller.local.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.method: SubscriptionsAcknowledgedNotification.methodName,
        Keys.params: SubscriptionsAcknowledgedNotification(
          notifications: SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithSubscriptionId(subscriptionId: id),
        ),
      });
    });
    final connection = _InspectingServerConnection(controller.foreign);
    addTearDown(connection.shutdown);

    Subscription open() => connection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    );

    final cancelled = open();
    final remaining = open();
    final cancelledEvents = cancelled.notifications.toList();
    final remainingEvents = <SubscriptionNotification>[];
    final remainingListener = remaining.notifications.listen(
      remainingEvents.add,
    );
    addTearDown(remainingListener.cancel);
    await Future.wait([cancelled.acknowledged, remaining.acknowledged]);

    controller.local.sink.add({
      Keys.jsonrpc: '2.0',
      Keys.method: CancelledNotification.methodName,
      Keys.params: CancelledNotification(requestId: cancelled.id!),
    });
    await cancelled.done.timeout(const Duration(seconds: 5));
    await expectLater(connection.pendingResults[cancelled.id]!, completes);

    controller.local.sink
      ..add({
        Keys.jsonrpc: '2.0',
        Keys.method: ToolListChangedNotification.methodName,
        Keys.params: ToolListChangedNotification.fromMap({
          Keys.meta: MetaWithSubscriptionId(subscriptionId: cancelled.id!),
          'late': true,
        }),
      })
      ..add({
        Keys.jsonrpc: '2.0',
        Keys.id: cancelled.id,
        Keys.error: {Keys.code: -32000, Keys.message: 'late result'},
      })
      ..add({
        Keys.jsonrpc: '2.0',
        Keys.method: ToolListChangedNotification.methodName,
        Keys.params: ToolListChangedNotification(
          meta: MetaWithSubscriptionId(subscriptionId: remaining.id!),
        ),
      });
    await pumpEventQueue();
    expect(await cancelledEvents, isEmpty);
    expect(remainingEvents, hasLength(1));

    var pingCompleted = false;
    final ping = connection.ping(timeout: const Duration(seconds: 30)).then((
      value,
    ) {
      pingCompleted = true;
      return value;
    });
    final pingMessage = await pingRequest.future;
    final pingId = RequestId(pingMessage[Keys.id]!);
    controller.local.sink.add({
      Keys.jsonrpc: '2.0',
      Keys.method: CancelledNotification.methodName,
      Keys.params: CancelledNotification(requestId: pingId),
    });
    await pumpEventQueue();
    expect(pingCompleted, isFalse);
    controller.local.sink.add({
      Keys.jsonrpc: '2.0',
      Keys.id: pingId,
      Keys.result: <String, Object?>{},
    });
    expect(await ping, isTrue);

    controller.local.sink.add({
      Keys.jsonrpc: '2.0',
      Keys.id: remaining.id,
      Keys.result: SubscriptionsListenResult(
        meta: MetaWithSubscriptionId(subscriptionId: remaining.id!),
      ),
    });
    await remaining.done;
  });

  test('closes over stdio with one cancellation notification', () async {
    final subscription = listen();
    final listener = subscription.notifications.listen((_) {});
    listener.pause();
    addTearDown(listener.cancel);
    await subscription.acknowledged.timeout(const Duration(seconds: 5));
    final other = listen();
    final otherEvents = <SubscriptionNotification>[];
    final otherListener = other.notifications.listen(otherEvents.add);
    addTearDown(otherListener.cancel);
    await other.acknowledged.timeout(const Duration(seconds: 5));

    await subscription.close().timeout(const Duration(seconds: 5));
    await subscription.done.timeout(const Duration(seconds: 5));
    await subscription.close().timeout(const Duration(seconds: 5));
    notifyToolsListChanged(other.id!);
    await pumpEventQueue();
    expect(otherEvents, hasLength(1));
    await expectLater(environment.serverConnection.ping(), completes);

    final cancelled =
        protocolLog.lines
            .where(
              (line) =>
                  line.startsWith('>>>') &&
                  line.contains(CancelledNotification.methodName),
            )
            .map(
              (line) =>
                  jsonDecode(line.substring(line.indexOf('{')))
                      as Map<String, Object?>,
            )
            .toList();
    expect(cancelled, hasLength(1));
    expect(cancelled.single, {
      Keys.jsonrpc: '2.0',
      Keys.method: CancelledNotification.methodName,
      Keys.params: {Keys.requestId: subscription.id},
    });
    await other.close().timeout(const Duration(seconds: 5));
  });

  test('local completion wins a cancellation transport error', () async {
    final controller = StreamChannelController<Map<String, Object?>>(
      sync: true,
    );
    late RequestId requestId;
    controller.local.stream.listen((message) {
      if (message[Keys.method] != SubscriptionsListenRequest.methodName) return;
      requestId = RequestId(message[Keys.id]!);
      controller.local.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.method: SubscriptionsAcknowledgedNotification.methodName,
        Keys.params: SubscriptionsAcknowledgedNotification(
          notifications: SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithSubscriptionId(subscriptionId: requestId),
        ),
      });
    });
    final channel = _ControlledCancellationChannel(
      controller.foreign,
      (id) => controller.local.sink.add({
        Keys.jsonrpc: '2.0',
        Keys.id: id,
        Keys.error: {Keys.code: -32000, Keys.message: 'cancelled transport'},
      }),
    );
    final client = TestMCPClient();
    final connection = client.connectServer(channel);
    addTearDown(client.shutdown);
    final subscription = connection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: client.capabilities,
      ),
    );
    await subscription.acknowledged;

    await expectLater(subscription.close(), completes);
    await expectLater(subscription.done, completes);
  });

  test(
    'delivers only the notifications carrying this subscription ID',
    () async {
      final first = listen();
      final firstEvents = <SubscriptionNotification>[];
      final firstListener = first.notifications.listen(firstEvents.add);
      addTearDown(firstListener.cancel);
      await first.acknowledged.timeout(const Duration(seconds: 5));

      final second = listen();
      final secondEvents = <SubscriptionNotification>[];
      final secondListener = second.notifications.listen(secondEvents.add);
      addTearDown(secondListener.cancel);
      await second.acknowledged.timeout(const Duration(seconds: 5));

      expect(
        second.id,
        isNot(first.id),
        reason: 'two subscriptions on one connection get two request IDs',
      );

      notifyToolsListChanged(second.id!);
      await pumpEventQueue();

      expect(
        firstEvents,
        isEmpty,
        reason: 'a notification named by another subscription is not ours',
      );
      expect(secondEvents, hasLength(1));
      expect(subscriptionIdOf(secondEvents.single), second.id);

      notifyToolsListChanged(first.id!);
      await pumpEventQueue();

      expect(firstEvents, hasLength(1));
      expect(subscriptionIdOf(firstEvents.single), first.id);
      expect(
        secondEvents,
        hasLength(1),
        reason: 'the second subscription got nothing more',
      );
    },
  );

  test('preserves each list change method', () async {
    final subscription = listen(
      SubscriptionFilter(
        toolsListChanged: true,
        promptsListChanged: true,
        resourcesListChanged: true,
      ),
    );
    final events = <SubscriptionNotification>[];
    final listener = subscription.notifications.listen(events.add);
    addTearDown(listener.cancel);
    await subscription.acknowledged.timeout(const Duration(seconds: 5));
    final meta = MetaWithSubscriptionId(subscriptionId: subscription.id!);

    environment.server
      ..sendNotification(
        ToolListChangedNotification.methodName,
        ToolListChangedNotification(meta: meta),
      )
      ..sendNotification(
        PromptListChangedNotification.methodName,
        PromptListChangedNotification(meta: meta),
      )
      ..sendNotification(
        ResourceListChangedNotification.methodName,
        ResourceListChangedNotification(meta: meta),
      );
    await pumpEventQueue();

    expect(events.map((event) => event.method), [
      ToolListChangedNotification.methodName,
      PromptListChangedNotification.methodName,
      ResourceListChangedNotification.methodName,
    ]);
    expect(events.map(subscriptionIdOf), everyElement(subscription.id));
  });

  test('drops a notification that carries no subscription ID', () async {
    final subscription = listen();
    final events = <SubscriptionNotification>[];
    final listener = subscription.notifications.listen(events.add);
    addTearDown(listener.cancel);
    await subscription.acknowledged.timeout(const Duration(seconds: 5));

    environment.server.sendNotification(
      ToolListChangedNotification.methodName,
      ToolListChangedNotification(),
    );
    await pumpEventQueue();

    expect(
      events,
      isEmpty,
      reason: 'an unnamed notification belongs to no subscription',
    );
  });

  test(
    'forwards notifications with malformed metadata to the connection stream',
    () async {
      final subscription = listen();
      final subscriptionEvents = <SubscriptionNotification>[];
      final subscriptionListener = subscription.notifications.listen(
        subscriptionEvents.add,
      );
      addTearDown(subscriptionListener.cancel);
      final connectionEvents = <ToolListChangedNotification?>[];
      final connectionListener = environment.serverConnection.toolListChanged
          .listen(connectionEvents.add);
      addTearDown(connectionListener.cancel);
      await subscription.acknowledged.timeout(const Duration(seconds: 5));

      for (final meta in [null, 'not a map']) {
        environment.server.sendNotification(
          ToolListChangedNotification.methodName,
          ToolListChangedNotification.fromMap({Keys.meta: meta}),
        );
      }
      await pumpEventQueue();

      expect(subscriptionEvents, isEmpty);
      expect(connectionEvents, hasLength(2));
    },
  );

  test('forwards a named notification to both streams', () async {
    final subscription = listen();
    final subscriptionEvents = <SubscriptionNotification>[];
    final subscriptionListener = subscription.notifications.listen(
      subscriptionEvents.add,
    );
    addTearDown(subscriptionListener.cancel);
    final connectionEvents = <ToolListChangedNotification?>[];
    final connectionListener = environment.serverConnection.toolListChanged
        .listen(connectionEvents.add);
    addTearDown(connectionListener.cancel);
    await subscription.acknowledged.timeout(const Duration(seconds: 5));

    notifyToolsListChanged(subscription.id!);
    await pumpEventQueue();

    expect(subscriptionEvents, hasLength(1));
    expect(subscriptionIdOf(subscriptionEvents.single), subscription.id);
    expect(connectionEvents, hasLength(1));
  });

  test('reaches no subscription when its ID matches none of them', () async {
    final first = listen();
    final firstEvents = <SubscriptionNotification>[];
    final firstListener = first.notifications.listen(firstEvents.add);
    addTearDown(firstListener.cancel);
    await first.acknowledged.timeout(const Duration(seconds: 5));

    final second = listen();
    final secondEvents = <SubscriptionNotification>[];
    final secondListener = second.notifications.listen(secondEvents.add);
    addTearDown(secondListener.cancel);
    await second.acknowledged.timeout(const Duration(seconds: 5));

    environment.server.sendNotification(
      ToolListChangedNotification.methodName,
      ToolListChangedNotification(
        meta: MetaWithSubscriptionId(
          subscriptionId: RequestId('no-open-subscription'),
        ),
      ),
    );
    await pumpEventQueue();

    expect(
      firstEvents,
      isEmpty,
      reason:
          'a subscription ID matching neither open subscription reaches '
          'none of them',
    );
    expect(secondEvents, isEmpty);
  });

  test(
    'completes with the result the server ends the subscription with',
    () async {
      final subscription = listen();
      var closed = false;
      final listener = subscription.notifications.listen(
        (_) {},
        onDone: () => closed = true,
      );
      listener.pause();
      addTearDown(listener.cancel);
      await subscription.acknowledged.timeout(const Duration(seconds: 5));

      var completed = false;
      unawaited(subscription.done.then((_) => completed = true));
      await pumpEventQueue();
      expect(
        completed,
        isFalse,
        reason: 'the subscription stays open until the server ends it',
      );

      unawaited(environment.server.shutdown());
      await subscription.done.timeout(const Duration(seconds: 5));
      expect(
        closed,
        isFalse,
        reason: 'a paused listener does not hold the subscription result',
      );
      listener.resume();
      await pumpEventQueue();
      expect(closed, isTrue, reason: 'the stream closes with the subscription');
      await subscription.close().timeout(const Duration(seconds: 5));
      expect(
        protocolLog.lines.where(
          (line) => line.contains(CancelledNotification.methodName),
        ),
        isEmpty,
        reason: 'closing a subscription the server ended sends nothing',
      );
    },
  );

  test('closing ends the notifications stream', () async {
    final subscription = listen();
    final done = Completer<void>();
    subscription.notifications.listen((_) {}, onDone: done.complete);
    await subscription.acknowledged.timeout(const Duration(seconds: 5));

    await subscription.close().timeout(const Duration(seconds: 5));
    await done.future.timeout(const Duration(seconds: 5));
  });

  test('leaves a subscription unacknowledged on a malformed ack', () async {
    final malformed = TestEnvironment(
      TestMCPClient(),
      (channel) => _CustomAckServer(
        channel,
        (subscriptionId) => [
          // Carries the filter, but nothing that names the subscription.
          SubscriptionsAcknowledgedNotification.fromMap({
            Keys.notifications: SubscriptionFilter(toolsListChanged: true),
          }),
          // Names the subscription, but reports no filter for it.
          SubscriptionsAcknowledgedNotification.fromMap({
            Keys.meta: MetaWithSubscriptionId(subscriptionId: subscriptionId),
          }),
        ],
      ),
    );
    await malformed.server.initialize(
      MCPServerInitialization(
        protocolVersion: ProtocolVersion.v2026_07_28,
        clientCapabilities: malformed.client.capabilities,
      ),
    );
    malformed.server.handleInitialized();

    final subscription = malformed.serverConnection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: malformed.client.capabilities,
      ),
    );
    malformed.server.nextSubscriptionId = subscription.id;
    await pumpEventQueue();

    await expectLater(
      subscription.acknowledged.timeout(Duration.zero),
      throwsA(isA<TimeoutException>()),
      reason: 'an acknowledgement missing a field reports no filter',
    );

    unawaited(malformed.server.shutdown());
    await subscription.done.timeout(const Duration(seconds: 5));
    await expectLater(
      subscription.acknowledged,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Closed before acknowledgement.',
        ),
      ),
    );
  });

  test('reports a refused subscription on both of its ends', () async {
    // A transport that does not name the subscription gets the request
    // refused, and neither end of the handle may hang on that.
    final subscription = environment.serverConnection.listen(
      SubscriptionFilter(toolsListChanged: true),
      meta: MetaWithRequestEnvelope(
        protocolVersion: ProtocolVersion.v2026_07_28,
        capabilities: environment.client.capabilities,
      ),
    );
    final streamError = Completer<Object>();
    final streamDone = Completer<void>();
    final listener = subscription.notifications.listen(
      (_) {},
      onError: streamError.complete,
      onDone: streamDone.complete,
    );
    listener.pause();
    addTearDown(listener.cancel);
    await expectLater(
      subscription.done.timeout(const Duration(seconds: 5)),
      throwsA(isA<RpcException>()),
    );
    await expectLater(
      subscription.acknowledged.timeout(const Duration(seconds: 5)),
      throwsA(isA<RpcException>()),
    );
    expect(streamError.isCompleted, isFalse);
    listener.resume();
    expect(await streamError.future, isA<RpcException>());
    await streamDone.future;
  });

  group('typed subscription streams', () {
    Future<(TestEnvironment<TestMCPClient, T>, Subscription)>
    initAndListen<T extends SubscriptionsSupport>(
      T Function(StreamChannel<Map<String, Object?>>) createServer,
      SubscriptionFilter filter, {
      void Function(T server)? beforeListen,
    }) async {
      final env = TestEnvironment(TestMCPClient(), createServer);
      await env.server.initialize(
        MCPServerInitialization(
          protocolVersion: ProtocolVersion.v2026_07_28,
          clientCapabilities: env.client.capabilities,
        ),
      );
      env.server.handleInitialized();
      beforeListen?.call(env.server);
      final subscription = env.serverConnection.listen(
        filter,
        meta: MetaWithRequestEnvelope(
          protocolVersion: ProtocolVersion.v2026_07_28,
          capabilities: env.client.capabilities,
        ),
      );
      env.server.nextSubscriptionId = subscription.id;
      return (env, subscription);
    }

    test(
      'returns typed streams for accepted filters and null for rejected ones',
      () async {
        final subscription = listen(
          SubscriptionFilter(
            toolsListChanged: true,
            promptsListChanged: true,
            resourcesListChanged: true,
            resourceSubscriptions: ['file:///a.txt'],
          ),
        );
        final toolsStream = await subscription.toolsListChanged;
        final promptsStream = await subscription.promptsListChanged;
        final resourcesStream = await subscription.resourcesListChanged;
        final updatedStream = await subscription.resourceUpdated;

        expect(toolsStream, isNotNull);
        expect(promptsStream, isNotNull);
        expect(resourcesStream, isNull);
        expect(updatedStream, isNull);

        final toolEvents = <ToolListChangedNotification>[];
        final promptEvents = <PromptListChangedNotification>[];
        final toolSub = toolsStream!.listen(toolEvents.add);
        final promptSub = promptsStream!.listen(promptEvents.add);
        addTearDown(toolSub.cancel);
        addTearDown(promptSub.cancel);

        final meta = MetaWithSubscriptionId(subscriptionId: subscription.id!);
        environment.server
          ..sendNotification(
            ToolListChangedNotification.methodName,
            ToolListChangedNotification(meta: meta),
          )
          ..sendNotification(
            PromptListChangedNotification.methodName,
            PromptListChangedNotification(meta: meta),
          );
        await pumpEventQueue();

        expect(toolEvents, hasLength(1));
        expect(promptEvents, hasLength(1));

        await subscription.close();
        await subscription.done;
      },
    );

    test(
      'resourcesListChanged and resourceUpdated filter and deliver events',
      () async {
        final resource = Resource(name: 'a', uri: 'file:///a.txt');
        final (resourceEnv, subscription) = await initAndListen(
          _ResourceSubscribingServer.new,
          SubscriptionFilter(
            resourcesListChanged: true,
            resourceSubscriptions: [resource.uri],
          ),
          beforeListen: (server) {
            server.addResource(
              resource,
              (_) => ReadResourceResult(contents: const []),
            );
          },
        );

        final resourcesStream = await subscription.resourcesListChanged;
        final updatedStream = await subscription.resourceUpdated;
        expect(resourcesStream, isNotNull);
        expect(updatedStream, isNotNull);
        expect(await subscription.toolsListChanged, isNull);

        final listEvents = <ResourceListChangedNotification>[];
        final updatedEvents = <ResourceUpdatedNotification>[];
        final listSub = resourcesStream!.listen(listEvents.add);
        final updatedSub = updatedStream!.listen(updatedEvents.add);
        addTearDown(listSub.cancel);
        addTearDown(updatedSub.cancel);

        final meta = MetaWithSubscriptionId(subscriptionId: subscription.id!);
        resourceEnv.server
          ..sendNotification(
            ResourceListChangedNotification.methodName,
            ResourceListChangedNotification(meta: meta),
          )
          ..sendNotification(
            ResourceUpdatedNotification.methodName,
            ResourceUpdatedNotification(
              uri: 'file:///unsubscribed.txt',
              meta: meta,
            ),
          )
          ..sendNotification(
            ResourceUpdatedNotification.methodName,
            ResourceUpdatedNotification(uri: resource.uri, meta: meta),
          );
        await pumpEventQueue();

        expect(listEvents, hasLength(1));
        expect(updatedEvents.map((event) => event.uri), [resource.uri]);
        await subscription.close();
        await subscription.done;
      },
    );

    test(
      'resourceUpdated returns null when acknowledged list is empty',
      () async {
        final (_, subscription) = await initAndListen(
          (channel) => _CustomAckServer(
            channel,
            (subscriptionId) => [
              SubscriptionsAcknowledgedNotification(
                notifications: SubscriptionFilter(
                  resourceSubscriptions: const [],
                ),
                meta: MetaWithSubscriptionId(subscriptionId: subscriptionId),
              ),
            ],
          ),
          SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
        );

        expect(await subscription.resourceUpdated, isNull);
        await subscription.close();
        await subscription.done;
      },
    );

    test(
      'supports multiple listeners and post-ack or post-close getters',
      () async {
        final subscription = listen();
        await subscription.acknowledged;

        final firstStream = (await subscription.toolsListChanged)!;
        final secondStream = (await subscription.toolsListChanged)!;
        final firstEvents = <ToolListChangedNotification>[];
        final secondEvents = <ToolListChangedNotification>[];
        final firstSub = firstStream.listen(firstEvents.add);
        final secondSub = secondStream.listen(secondEvents.add);
        addTearDown(firstSub.cancel);
        addTearDown(secondSub.cancel);

        notifyToolsListChanged(subscription.id!);
        await pumpEventQueue();
        expect(firstEvents, hasLength(1));
        expect(secondEvents, hasLength(1));

        await subscription.close().timeout(const Duration(seconds: 5));
        await subscription.done.timeout(const Duration(seconds: 5));

        final afterClose = (await subscription.toolsListChanged)!;
        final done = Completer<void>();
        final afterSub = afterClose.listen((_) {}, onDone: done.complete);
        addTearDown(afterSub.cancel);
        await done.future.timeout(const Duration(seconds: 5));
      },
    );

    test('closing the subscription closes typed streams', () async {
      final subscription = listen();
      final toolsStream = (await subscription.toolsListChanged)!;
      final done = Completer<void>();
      final sub = toolsStream.listen((_) {}, onDone: done.complete);
      addTearDown(sub.cancel);

      await subscription.close().timeout(const Duration(seconds: 5));
      await subscription.done.timeout(const Duration(seconds: 5));
      await done.future.timeout(const Duration(seconds: 5));
    });

    test(
      'connection shutdown closes open typed streams without an error',
      () async {
        final uncaughtErrors = <Object>[];
        await runZonedGuarded(() async {
          final subscription = listen();
          final toolsStream = (await subscription.toolsListChanged)!;
          final done = Completer<void>();
          final sub = toolsStream.listen((_) {}, onDone: done.complete);
          addTearDown(sub.cancel);

          await environment.serverConnection.shutdown();
          await subscription.done.timeout(const Duration(seconds: 5));
          await done.future.timeout(const Duration(seconds: 5));
          await pumpEventQueue();
        }, (error, _) => uncaughtErrors.add(error));

        expect(uncaughtErrors, isEmpty);
      },
    );

    test(
      'propagates error when subscription fails before acknowledgement',
      () async {
        final subscription = environment.serverConnection.listen(
          SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithRequestEnvelope(
            protocolVersion: ProtocolVersion.v2026_07_28,
            capabilities: environment.client.capabilities,
          ),
        );

        await expectLater(
          subscription.toolsListChanged,
          throwsA(isA<RpcException>()),
        );
        await expectLater(subscription.done, throwsA(isA<RpcException>()));
      },
    );
  });

  group('legacy subscriptions', () {
    late TestEnvironment<TestMCPClient, _LegacyServer> legacy;

    Future<void> initializeLegacy([
      ServerCapabilities? capabilities,
      _LegacyServer Function(StreamChannel<Map<String, Object?>>) createServer =
          _LegacyServer.new,
    ]) async {
      legacy = TestEnvironment(
        TestMCPClient(),
        createServer,
        protocolLogSink: protocolLog,
      );
      (legacy.server.capabilities as Map<String, Object?>).addAll(
        (capabilities ??
                ServerCapabilities(
                  tools: Tools(listChanged: true),
                  prompts: Prompts(listChanged: true),
                  resources: Resources(listChanged: true, subscribe: true),
                ))
            as Map<String, Object?>,
      );
      await legacy.initializeServer(
        protocolVersion: ProtocolVersion.v2025_11_25,
      );
    }

    Subscription listenLegacy([SubscriptionFilter? notifications]) =>
        legacy.serverConnection.listen(
          notifications ?? SubscriptionFilter(toolsListChanged: true),
          meta: MetaWithRequestEnvelope(
            protocolVersion: ProtocolVersion.v2025_11_25,
            capabilities: legacy.client.capabilities,
          ),
        );

    void notifyListChanges() {
      legacy.server
        ..sendNotification(
          ToolListChangedNotification.methodName,
          ToolListChangedNotification(),
        )
        ..sendNotification(
          PromptListChangedNotification.methodName,
          PromptListChangedNotification(),
        )
        ..sendNotification(
          ResourceListChangedNotification.methodName,
          ResourceListChangedNotification(),
        );
    }

    test('sends neither a listen request nor a cancellation', () async {
      await initializeLegacy();
      protocolLog.lines.clear();
      final subscription = listenLegacy();

      expect(subscription.id, isNull);
      expect((await subscription.acknowledged).toolsListChanged, isTrue);
      await subscription.close();
      await pumpEventQueue();

      expect(protocolLog.lines, isEmpty);
    });

    for (final listChanged in [true, false, null]) {
      test('acknowledges capabilities with listChanged $listChanged', () async {
        await initializeLegacy(
          ServerCapabilities(
            tools: Tools(listChanged: listChanged),
            prompts: Prompts(listChanged: listChanged),
            resources: Resources(listChanged: listChanged, subscribe: true),
          ),
        );
        final subscription = listenLegacy(
          SubscriptionFilter(
            toolsListChanged: true,
            promptsListChanged: true,
            resourcesListChanged: true,
            resourceSubscriptions: ['file:///watched.txt'],
          ),
        );
        final accepted = await subscription.acknowledged.timeout(
          const Duration(seconds: 5),
        );

        expect(
          accepted.toolsListChanged,
          listChanged == true ? isTrue : isNull,
        );
        expect(
          accepted.promptsListChanged,
          listChanged == true ? isTrue : isNull,
        );
        expect(
          accepted.resourcesListChanged,
          listChanged == true ? isTrue : isNull,
        );
        expect(accepted.resourceSubscriptions, ['file:///watched.txt']);
      });
    }

    test('keeps filter keys it does not know in the acknowledgement', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter.fromMap({
          Keys.toolsListChanged: true,
          'futureNotifications': {'enabled': true},
        }),
      );

      expect(await subscription.acknowledged, {
        Keys.toolsListChanged: true,
        'futureNotifications': {'enabled': true},
      });
    });

    test('leaves resource subscriptions out without subscribe', () async {
      await initializeLegacy(
        ServerCapabilities(resources: Resources(listChanged: true)),
      );
      final subscription = listenLegacy(
        SubscriptionFilter(
          resourcesListChanged: true,
          resourceSubscriptions: ['file:///watched.txt'],
        ),
      );

      expect(await subscription.acknowledged, {
        Keys.resourcesListChanged: true,
      });
      await subscription.close();
      await pumpEventQueue();
      expect(legacy.server.subscribed, isEmpty);
      expect(legacy.server.unsubscribed, isEmpty);
    });

    test('subscribes to each resource and forwards only its updates', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(
          resourceSubscriptions: ['file:///a.txt', 'file:///b.txt'],
        ),
      );
      final events = <SubscriptionNotification>[];
      final listener = subscription.notifications.listen(events.add);
      addTearDown(listener.cancel);

      expect((await subscription.acknowledged).resourceSubscriptions, [
        'file:///a.txt',
        'file:///b.txt',
      ]);
      expect(legacy.server.subscribed, ['file:///a.txt', 'file:///b.txt']);
      for (final uri in ['file:///a.txt', 'file:///c.txt']) {
        legacy.server.sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: uri),
        );
      }
      await pumpEventQueue();
      expect(events.map((event) => event.method), [
        ResourceUpdatedNotification.methodName,
      ]);
      expect(
        (events.single.params as ResourceUpdatedNotification).uri,
        'file:///a.txt',
      );

      await subscription.close();
      await pumpEventQueue();
      expect(legacy.server.unsubscribed, ['file:///a.txt', 'file:///b.txt']);
    });

    test(
      'unsubscribes a shared resource once the last handle closes',
      () async {
        await initializeLegacy();
        final first = listenLegacy(
          SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
        );
        final second = listenLegacy(
          SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
        );
        final secondEvents = <SubscriptionNotification>[];
        final secondListener = second.notifications.listen(secondEvents.add);
        addTearDown(secondListener.cancel);
        await first.acknowledged;
        await second.acknowledged;
        expect(legacy.server.subscribed, ['file:///a.txt']);

        await first.close();
        await pumpEventQueue();
        expect(legacy.server.unsubscribed, isEmpty);
        legacy.server.sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: 'file:///a.txt'),
        );
        await pumpEventQueue();
        expect(secondEvents, hasLength(1));

        await second.close();
        await pumpEventQueue();
        expect(legacy.server.unsubscribed, ['file:///a.txt']);
      },
    );

    test('leaves a refused resource out of the acknowledgement', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(
          toolsListChanged: true,
          resourceSubscriptions: [
            'file:///a.txt',
            _LegacyServer.refusedUri,
            'file:///b.txt',
          ],
        ),
      );
      final events = <SubscriptionNotification>[];
      final listener = subscription.notifications.listen(events.add);
      addTearDown(listener.cancel);
      var done = false;
      unawaited(subscription.done.then((_) => done = true));

      expect(await subscription.acknowledged, {
        Keys.toolsListChanged: true,
        Keys.resourceSubscriptions: ['file:///a.txt', 'file:///b.txt'],
      });
      for (final uri in [_LegacyServer.refusedUri, 'file:///a.txt']) {
        legacy.server.sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: uri),
        );
      }
      await pumpEventQueue();
      expect(
        events.map(
          (event) => (event.params as ResourceUpdatedNotification).uri,
        ),
        ['file:///a.txt'],
      );
      expect(done, isFalse);

      await subscription.close();
      await subscription.done;
      await pumpEventQueue();
      expect(legacy.server.unsubscribed, ['file:///a.txt', 'file:///b.txt']);
    });

    test(
      'forwards notifications sent right after a subscribe response',
      () async {
        await initializeLegacy(
          null,
          (channel) => _LegacyServer(_notifyingAfterSubscribe(channel)),
        );
        final subscription = listenLegacy(
          SubscriptionFilter(
            toolsListChanged: true,
            resourceSubscriptions: ['file:///a.txt'],
          ),
        );
        final events = <SubscriptionNotification>[];
        final listener = subscription.notifications.listen(events.add);
        addTearDown(listener.cancel);

        await subscription.acknowledged;
        await pumpEventQueue();
        expect(events.map((event) => event.method), [
          ResourceUpdatedNotification.methodName,
          ToolListChangedNotification.methodName,
        ]);
        expect(
          (events.first.params as ResourceUpdatedNotification).uri,
          'file:///a.txt',
        );
        await subscription.close();
      },
    );

    test(
      'forwards an update sent while another subscribe is pending',
      () async {
        await initializeLegacy(
          null,
          (channel) => _LegacyServer(
            _updatingBeforeLaterSubscribe(
              channel,
              first: 'file:///a.txt',
              later: 'file:///b.txt',
            ),
          ),
        );
        final subscription = listenLegacy(
          SubscriptionFilter(
            resourceSubscriptions: ['file:///a.txt', 'file:///b.txt'],
          ),
        );
        final events = <SubscriptionNotification>[];
        final listener = subscription.notifications.listen(events.add);
        addTearDown(listener.cancel);

        expect((await subscription.acknowledged).resourceSubscriptions, [
          'file:///a.txt',
          'file:///b.txt',
        ]);
        await pumpEventQueue();
        expect(events.map((event) => event.method), [
          ResourceUpdatedNotification.methodName,
        ]);
        expect(
          (events.single.params as ResourceUpdatedNotification).uri,
          'file:///a.txt',
        );
        await subscription.close();
      },
    );

    test('leaves resource subscriptions out when all are refused', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(
          toolsListChanged: true,
          resourceSubscriptions: [_LegacyServer.refusedUri],
        ),
      );

      expect(await subscription.acknowledged, {Keys.toolsListChanged: true});
      await subscription.close();
      await pumpEventQueue();
      expect(legacy.server.unsubscribed, isEmpty);
    });

    test('closes even if the server fails to unsubscribe', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(resourceSubscriptions: [_LegacyServer.stuckUri]),
      );
      await subscription.acknowledged;

      await subscription.close();
      await pumpEventQueue();
      expect(legacy.server.unsubscribed, [_LegacyServer.stuckUri]);
    });

    test('unsubscribes when closed before the subscribe response', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
      );

      await subscription.close();
      await expectLater(subscription.acknowledged, throwsStateError);
      await pumpEventQueue();
      // The server handles the subscribe request first, so it must be undone.
      expect(legacy.server.requests, [
        (SubscribeRequest.methodName, 'file:///a.txt'),
        (UnsubscribeRequest.methodName, 'file:///a.txt'),
      ]);
    });

    test(
      'resubscribes a resource right after its last handle closes',
      () async {
        await initializeLegacy();
        final first = listenLegacy(
          SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
        );
        await first.acknowledged;

        final closed = first.close();
        final second = listenLegacy(
          SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
        );
        await closed;

        expect((await second.acknowledged).resourceSubscriptions, [
          'file:///a.txt',
        ]);
        await pumpEventQueue();
        expect(legacy.server.requests, [
          (SubscribeRequest.methodName, 'file:///a.txt'),
          (UnsubscribeRequest.methodName, 'file:///a.txt'),
          (SubscribeRequest.methodName, 'file:///a.txt'),
        ]);
        await second.close();
      },
    );

    test('leaves missing capabilities unacknowledged', () async {
      await initializeLegacy(ServerCapabilities());
      final subscription = listenLegacy(
        SubscriptionFilter(
          toolsListChanged: true,
          promptsListChanged: true,
          resourcesListChanged: true,
        ),
      );

      expect(await subscription.acknowledged, isEmpty);
    });

    test('forwards only accepted list changes from the connection', () async {
      await initializeLegacy(
        ServerCapabilities(
          tools: Tools(listChanged: true),
          prompts: Prompts(listChanged: false),
          resources: Resources(listChanged: true, subscribe: true),
        ),
      );
      final subscription = listenLegacy(
        SubscriptionFilter(
          toolsListChanged: true,
          promptsListChanged: true,
          resourcesListChanged: true,
          resourceSubscriptions: ['file:///watched.txt'],
        ),
      );
      final events = <SubscriptionNotification>[];
      final listener = subscription.notifications.listen(events.add);
      addTearDown(listener.cancel);
      final connectionEvents = <ToolListChangedNotification?>[];
      final connectionListener = legacy.serverConnection.toolListChanged.listen(
        connectionEvents.add,
      );
      addTearDown(connectionListener.cancel);
      await subscription.acknowledged;

      notifyListChanges();
      legacy.server.sendNotification(
        ResourceUpdatedNotification.methodName,
        ResourceUpdatedNotification(uri: 'file:///watched.txt'),
      );
      await pumpEventQueue();

      expect(events.map((event) => event.method), [
        ToolListChangedNotification.methodName,
        ResourceListChangedNotification.methodName,
        ResourceUpdatedNotification.methodName,
      ]);
      expect(events.first.params, same(connectionEvents.single));
    });

    test('leaves false and omitted filter types out', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(toolsListChanged: true, promptsListChanged: false),
      );
      final events = <SubscriptionNotification>[];
      final listener = subscription.notifications.listen(events.add);
      addTearDown(listener.cancel);
      final accepted = await subscription.acknowledged;

      expect(accepted.toolsListChanged, isTrue);
      expect(accepted.promptsListChanged, isNull);
      expect(accepted.resourcesListChanged, isNull);
      notifyListChanges();
      await pumpEventQueue();

      expect(events.map((event) => event.method), [
        ToolListChangedNotification.methodName,
      ]);
    });

    test(
      'preserves each list change method, including omitted params',
      () async {
        await initializeLegacy();
        final subscription = listenLegacy(
          SubscriptionFilter(
            toolsListChanged: true,
            promptsListChanged: true,
            resourcesListChanged: true,
          ),
        );
        final events = <SubscriptionNotification>[];
        final listener = subscription.notifications.listen(events.add);
        addTearDown(listener.cancel);
        await subscription.acknowledged;

        for (final method in [
          ToolListChangedNotification.methodName,
          PromptListChangedNotification.methodName,
          ResourceListChangedNotification.methodName,
        ]) {
          legacy.server.sendNotification(method);
        }
        await pumpEventQueue();

        expect(events.map((event) => event.method), [
          ToolListChangedNotification.methodName,
          PromptListChangedNotification.methodName,
          ResourceListChangedNotification.methodName,
        ]);
        expect(events.map((event) => event.params), everyElement(isEmpty));
      },
    );

    test('close finishes the handle even with a paused listener', () async {
      await initializeLegacy();
      final subscription = listenLegacy();
      var closed = false;
      final listener = subscription.notifications.listen(
        (_) {},
        onDone: () => closed = true,
      );
      listener.pause();
      addTearDown(listener.cancel);

      await subscription.close().timeout(const Duration(seconds: 5));
      await subscription.done.timeout(const Duration(seconds: 5));
      await subscription.close();
      expect(closed, isFalse);
      listener.resume();
      await pumpEventQueue();
      expect(closed, isTrue);
      expect(legacy.serverConnection.isActive, isTrue);
    });

    test('two handles remain independent when one closes', () async {
      await initializeLegacy();
      final first = listenLegacy();
      final second = listenLegacy();
      final firstEvents = <SubscriptionNotification>[];
      final firstListener = first.notifications.listen(firstEvents.add);
      addTearDown(firstListener.cancel);
      final secondEvents = <SubscriptionNotification>[];
      final secondListener = second.notifications.listen(secondEvents.add);
      addTearDown(secondListener.cancel);
      var secondDone = false;
      unawaited(second.done.then((_) => secondDone = true));

      notifyListChanges();
      await pumpEventQueue();
      expect(firstEvents, hasLength(1));
      expect(secondEvents, hasLength(1));
      await first.close();
      notifyListChanges();
      await pumpEventQueue();

      expect(firstEvents, hasLength(1));
      expect(secondEvents, hasLength(2));
      expect(secondDone, isFalse);
      await second.close();
      await second.done;
    });

    test('closing the connection finishes an open handle', () async {
      await initializeLegacy();
      final subscription = listenLegacy();
      final notifications = subscription.notifications.toList();

      await legacy.serverConnection.shutdown();
      await subscription.done.timeout(const Duration(seconds: 5));
      expect(await notifications, isEmpty);
      await subscription.close();
    });

    test('closing the connection does not unsubscribe resources', () async {
      await initializeLegacy();
      final subscription = listenLegacy(
        SubscriptionFilter(resourceSubscriptions: ['file:///a.txt']),
      );
      await subscription.acknowledged;
      protocolLog.lines.clear();

      await legacy.serverConnection.shutdown();
      await subscription.done.timeout(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(legacy.server.unsubscribed, isEmpty);
      expect(
        protocolLog.lines,
        isNot(contains(contains(UnsubscribeRequest.methodName))),
      );
    });

    test(
      'typed streams mirror server capabilities and refused resources',
      () async {
        await initializeLegacy(
          ServerCapabilities(
            tools: Tools(listChanged: true),
            prompts: Prompts(listChanged: false),
            resources: Resources(listChanged: true, subscribe: true),
          ),
        );
        final subscription = listenLegacy(
          SubscriptionFilter(
            toolsListChanged: true,
            promptsListChanged: true,
            resourcesListChanged: true,
            resourceSubscriptions: ['file:///a.txt'],
          ),
        );

        final toolsStream = await subscription.toolsListChanged;
        final promptsStream = await subscription.promptsListChanged;
        final resourcesStream = await subscription.resourcesListChanged;
        final updatedStream = await subscription.resourceUpdated;

        expect(toolsStream, isNotNull);
        expect(promptsStream, isNull);
        expect(resourcesStream, isNotNull);
        expect(updatedStream, isNotNull);

        final toolEvents = <ToolListChangedNotification>[];
        final resourceEvents = <ResourceListChangedNotification>[];
        final updatedEvents = <ResourceUpdatedNotification>[];
        final toolSub = toolsStream!.listen(toolEvents.add);
        final resourceSub = resourcesStream!.listen(resourceEvents.add);
        final updatedSub = updatedStream!.listen(updatedEvents.add);
        addTearDown(toolSub.cancel);
        addTearDown(resourceSub.cancel);
        addTearDown(updatedSub.cancel);

        notifyListChanges();
        legacy.server.sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: 'file:///a.txt'),
        );
        await pumpEventQueue();

        expect(toolEvents, hasLength(1));
        expect(resourceEvents, hasLength(1));
        expect(updatedEvents.map((event) => event.uri), ['file:///a.txt']);

        await subscription.close();
        await subscription.done;
      },
    );

    test(
      'resourceUpdated returns null when all legacy resources are refused',
      () async {
        await initializeLegacy();
        final subscription = listenLegacy(
          SubscriptionFilter(
            toolsListChanged: true,
            resourceSubscriptions: [_LegacyServer.refusedUri],
          ),
        );

        expect(await subscription.toolsListChanged, isNotNull);
        expect(await subscription.resourceUpdated, isNull);
        await subscription.close();
        await subscription.done;
      },
    );

    test('resourceUpdated filters partially refused legacy resources and keeps '
        'early updates', () async {
      await initializeLegacy(
        null,
        (channel) => _LegacyServer(
          _updatingBeforeLaterSubscribe(
            channel,
            first: 'file:///a.txt',
            later: 'file:///b.txt',
          ),
        ),
      );
      final subscription = listenLegacy(
        SubscriptionFilter(
          resourceSubscriptions: [
            'file:///a.txt',
            _LegacyServer.refusedUri,
            'file:///b.txt',
          ],
        ),
      );

      final updatedStream = (await subscription.resourceUpdated)!;
      final events = <ResourceUpdatedNotification>[];
      final sub = updatedStream.listen(events.add);
      addTearDown(sub.cancel);

      await pumpEventQueue();
      expect(events.map((event) => event.uri), ['file:///a.txt']);

      legacy.server
        ..sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: _LegacyServer.refusedUri),
        )
        ..sendNotification(
          ResourceUpdatedNotification.methodName,
          ResourceUpdatedNotification(uri: 'file:///b.txt'),
        );
      await pumpEventQueue();
      expect(events.map((event) => event.uri), [
        'file:///a.txt',
        'file:///b.txt',
      ]);

      await subscription.close();
      await subscription.done;
    });
  });
}
