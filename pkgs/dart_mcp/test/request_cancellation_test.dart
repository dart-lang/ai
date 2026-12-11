// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/src/shared.dart' show RequestCancellation;
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

void main() {
  group('a client', () {
    test('cancels a call with a notification and stops waiting', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'slow'),
        cancellationToken: token,
      );
      await pumpEventQueue();

      token.cancel(reason: 'user said so');

      await expectLater(
        result,
        throwsA(
          isA<RequestCancelledException>().having(
            (e) => e.reason,
            'reason',
            'user said so',
          ),
        ),
      );
      await pumpEventQueue();
      expect(token.isCancelled, isTrue);
      expect(wire.cancellations, [
        {'requestId': wire.requestIds.single, 'reason': 'user said so'},
      ]);
    });

    test('ignores a response that arrives after the cancellation', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'slow'),
        cancellationToken: token,
      );
      await pumpEventQueue();
      token.cancel();
      await expectLater(result, throwsA(isA<RequestCancelledException>()));

      wire.respond(wire.requestIds.single, {'content': <Object?>[]});
      await pumpEventQueue();

      expect(wire.connection.isActive, isTrue);
      final next = wire.connection.callTool(CallToolRequest(name: 'next'));
      await pumpEventQueue();
      wire.respond(wire.requestIds.last, {'content': <Object?>[]});
      expect((await next).content, isEmpty);
    });

    test('fails the call when the response raced the cancellation', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'slow'),
        cancellationToken: token,
      );
      await pumpEventQueue();

      wire.respond(wire.requestIds.single, {'content': <Object?>[]});
      token.cancel();

      await expectLater(result, throwsA(isA<RequestCancelledException>()));
    });

    test('sends nothing for a token cancelled before the call', () async {
      final wire = _ClientWire();
      final token = CancellationToken()..cancel(reason: 'never mind');

      await expectLater(
        wire.connection.callTool(
          CallToolRequest(name: 'slow'),
          cancellationToken: token,
        ),
        throwsA(
          isA<RequestCancelledException>().having(
            (e) => e.reason,
            'reason',
            'never mind',
          ),
        ),
      );
      await pumpEventQueue();
      expect(wire.requestIds, isEmpty);
      expect(wire.cancellations, isEmpty);
    });

    test('disposes the token once the call finishes', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'done'),
        cancellationToken: token,
      );
      await pumpEventQueue();
      wire.respond(wire.requestIds.single, {'content': <Object?>[]});
      expect((await result).content, isEmpty);

      token.cancel();
      await pumpEventQueue();

      expect(token.isCancelled, isFalse);
      expect(wire.cancellations, isEmpty);
    });

    test('cancels once when cancelled twice', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'slow'),
        cancellationToken: token,
      );
      await pumpEventQueue();

      token
        ..cancel(reason: 'first')
        ..cancel(reason: 'second');

      await expectLater(
        result,
        throwsA(
          isA<RequestCancelledException>().having(
            (e) => e.reason,
            'reason',
            'first',
          ),
        ),
      );
      await pumpEventQueue();
      expect(token.reason, 'first');
      expect(wire.cancellations, hasLength(1));
    });

    test('rejects a token passed to a second request', () async {
      final wire = _ClientWire();
      final token = CancellationToken();
      final first = wire.connection.callTool(
        CallToolRequest(name: 'first'),
        cancellationToken: token,
      );
      await pumpEventQueue();

      await expectLater(
        wire.connection.callTool(
          CallToolRequest(name: 'second'),
          cancellationToken: token,
        ),
        throwsStateError,
      );
      wire.respond(wire.requestIds.single, {'content': <Object?>[]});
      await first;
      await expectLater(
        wire.connection.listTools(cancellationToken: token),
        throwsStateError,
      );
      expect(wire.requestIds, hasLength(1));
    });

    test('refuses a token on initialize', () async {
      final wire = _ClientWire(protocolVersion: null);

      await expectLater(
        wire.connection.sendRequest<InitializeResult>(
          InitializeRequest.methodName,
          request: InitializeRequest(
            protocolVersion: ProtocolVersion.v2025_11_25,
            capabilities: ClientCapabilities(),
            clientInfo: Implementation(name: 'client', version: '1'),
          ),
          cancellationToken: CancellationToken(),
        ),
        throwsArgumentError,
      );
      expect(wire.requestIds, isEmpty);
    });

    test('cancels a list call waiting on an identical one', () async {
      final wire = _ClientWire(protocolVersion: ProtocolVersion.v2026_07_28);
      final first = wire.connection.listTools(request: ListToolsRequest());
      await pumpEventQueue();
      final token = CancellationToken();
      final second = wire.connection.listTools(
        request: ListToolsRequest(),
        cancellationToken: token,
      );
      await pumpEventQueue();

      token.cancel();

      await expectLater(second, throwsA(isA<RequestCancelledException>()));
      wire.respond(wire.requestIds.single, {
        'tools': <Object?>[],
        'resultType': 'complete',
        'ttlMs': 0,
        'cacheScope': 'private',
      });
      expect((await first).tools, isEmpty);
      await pumpEventQueue();
      expect(wire.requestIds, hasLength(1));
      expect(wire.cancellations, isEmpty);
    });

    test('cancels through a channel that closes the request', () async {
      final cancelled = <RequestId>[];
      final wire = _ClientWire(
        protocolVersion: ProtocolVersion.v2026_07_28,
        wrap: (channel) => _CancellingChannel(channel, cancelled.add),
      );
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'slow'),
        cancellationToken: token,
      );
      await pumpEventQueue();

      token.cancel();

      await expectLater(result, throwsA(isA<RequestCancelledException>()));
      await pumpEventQueue();
      expect(cancelled, [wire.requestIds.single]);
      expect(wire.cancellations, isEmpty);
    });

    test('fails an input_required call while its handler runs', () async {
      final client = _GatedElicitationClient();
      final wire = _ClientWire(
        client: client,
        protocolVersion: ProtocolVersion.v2026_07_28,
      );
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'asks'),
        cancellationToken: token,
      );
      await pumpEventQueue();
      wire.respond(wire.requestIds.single, {
        'resultType': 'input_required',
        'inputRequests': {'first': _elicitation, 'second': _elicitation},
      });
      await client.asked.future;

      token.cancel();

      await expectLater(result, throwsA(isA<RequestCancelledException>()));
      client.answer.complete();
      await pumpEventQueue();
      expect(client.elicitations, 1);
      expect(wire.requestIds, hasLength(1));
      expect(wire.cancellations, isEmpty);
    });

    test('cancels the retry an input_required call sent', () async {
      final client = _GatedElicitationClient()..answer.complete();
      final wire = _ClientWire(
        client: client,
        protocolVersion: ProtocolVersion.v2026_07_28,
      );
      final token = CancellationToken();
      final result = wire.connection.callTool(
        CallToolRequest(name: 'asks'),
        cancellationToken: token,
      );
      await pumpEventQueue();
      wire.respond(wire.requestIds.single, {
        'resultType': 'input_required',
        'inputRequests': {'answer': _elicitation},
      });
      await pumpEventQueue();
      expect(wire.requestIds, hasLength(2));

      token.cancel();

      await expectLater(result, throwsA(isA<RequestCancelledException>()));
      await pumpEventQueue();
      expect(wire.cancellations, [
        {'requestId': wire.requestIds.last},
      ]);
    });
  });

  group('a server', () {
    test('cancels its request with a notification', () async {
      final wire = await _ServerWire.start();
      final token = CancellationToken();
      final result = wire.server.sendRequest<EmptyResult>(
        PingRequest.methodName,
        request: PingRequest(),
        cancellationToken: token,
      );
      await pumpEventQueue();

      token.cancel(reason: 'too slow');

      await expectLater(result, throwsA(isA<RequestCancelledException>()));
      await pumpEventQueue();
      expect(wire.cancellations, [
        {'requestId': wire.requestIds.single, 'reason': 'too slow'},
      ]);
    });

    test('notifies from a handler whose own request was cancelled', () async {
      final wire = await _ServerWire.start();
      final cancelled = Completer<void>();
      wire.server.registerRequestHandler('test/slow', (Request? _) async {
        final token = CancellationToken();
        final pong = expectLater(
          wire.server.sendRequest<EmptyResult>(
            PingRequest.methodName,
            request: PingRequest(),
            cancellationToken: token,
          ),
          throwsA(isA<RequestCancelledException>()),
        );
        await cancelled.future;
        token.cancel();
        await pong;
        return EmptyResult();
      });
      wire.toPeer.add({'jsonrpc': '2.0', 'id': 'slow', 'method': 'test/slow'});
      await pumpEventQueue();
      wire.toPeer.add({
        'jsonrpc': '2.0',
        'method': CancelledNotification.methodName,
        'params': {'requestId': 'slow'},
      });
      await pumpEventQueue();

      cancelled.complete();
      await pumpEventQueue();

      expect(wire.cancellations, [
        {'requestId': wire.requestIds.single},
      ]);
    });
  });
}

final _elicitation = {
  'method': ElicitRequest.methodName,
  'params': ElicitRequest.form(
    message: 'Which one?',
    requestedSchema: ObjectSchema(),
  ),
};

mixin _Frames {
  final toPeer = StreamController<Map<String, Object?>>();
  final fromPeer = StreamController<Map<String, Object?>>();
  final frames = <Map<String, Object?>>[];

  StreamChannel<Map<String, Object?>> get channel {
    fromPeer.stream.listen(frames.add);
    return StreamChannel.withCloseGuarantee(toPeer.stream, fromPeer.sink);
  }

  List<Object?> get requestIds => [
    for (final frame in frames)
      if (frame.containsKey('method') && frame.containsKey('id')) frame['id'],
  ];

  List<Map<String, Object?>> get cancellations => [
    for (final frame in frames)
      if (frame['method'] == CancelledNotification.methodName)
        frame['params'] as Map<String, Object?>,
  ];

  void respond(Object? id, Map<String, Object?> result) =>
      toPeer.add({'jsonrpc': '2.0', 'id': id, 'result': result});
}

final class _ClientWire with _Frames {
  late final ServerConnection connection;

  _ClientWire({
    MCPClient? client,
    ProtocolVersion? protocolVersion = ProtocolVersion.v2025_11_25,
    StreamChannel<Map<String, Object?>> Function(
      StreamChannel<Map<String, Object?>>,
    )?
    wrap,
  }) {
    client ??= MCPClient(Implementation(name: 'client', version: '1'));
    final raw = channel;
    connection = client.connectServer(wrap?.call(raw) ?? raw);
    connection
      ..protocolVersion = protocolVersion
      ..inputRequiredRetryDelay = null
      ..serverInfo = Implementation(name: 'server', version: '1');
    addTearDown(client.shutdown);
  }
}

final class _ServerWire with _Frames {
  late final _Server server;

  static Future<_ServerWire> start() async {
    final wire = _ServerWire();
    wire.server = _Server(wire.channel);
    addTearDown(wire.server.shutdown);
    await wire.server.initialize(
      MCPServerInitialization(
        protocolVersion: ProtocolVersion.v2025_11_25,
        clientCapabilities: ClientCapabilities(),
      ),
    );
    return wire;
  }
}

final class _Server extends MCPServer {
  _Server(super.channel)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'server', version: '1'),
      );
}

final class _GatedElicitationClient extends MCPClient
    with ElicitationFormSupport {
  final asked = Completer<void>();
  final answer = Completer<void>();
  int elicitations = 0;

  _GatedElicitationClient()
    : super(Implementation(name: 'client', version: '1'));

  @override
  Future<ElicitResult> handleElicitation(
    ElicitRequest request,
    ServerConnection connection,
  ) async {
    if (elicitations++ == 0) asked.complete();
    await answer.future;
    return ElicitResult(action: ElicitationAction.decline);
  }
}

final class _CancellingChannel
    extends DelegatingStreamChannel<Map<String, Object?>>
    implements RequestCancellation {
  _CancellingChannel(super.channel, this.onCancel);

  final void Function(RequestId id) onCancel;

  @override
  Future<void> cancelRequest(RequestId requestId) async => onCancel(requestId);
}
