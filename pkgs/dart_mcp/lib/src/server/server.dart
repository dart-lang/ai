// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:collection';

import 'package:async/async.dart' show StreamSinkTransformer;
import 'package:json_rpc_2/error_code.dart' as error_code;
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:meta/meta.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:stream_transform/stream_transform.dart';

import '../api/api.dart';
import '../shared.dart';
import '../utils/constants.dart';
import '../utils/json_rpc_2_object.dart';
import '../utils/request_envelope.dart';

part 'completions_support.dart';
part 'elicitation_request_support.dart';
part 'legacy_input_required_shim.dart';
part 'logging_support.dart';
part 'prompts_support.dart';
part 'request_scoped.dart';
part 'resources_support.dart';
part 'roots_tracking_support.dart';
part 'subscriptions_support.dart';
part 'tools_support.dart';

/// Base class to extend when implementing an MCP server.
///
/// Actual functionality beyond server initialization is done by mixing in
/// additional support mixins such as [ToolsSupport], [ResourcesSupport] etc.
abstract base class MCPServer extends MCPBase {
  /// Completes when this server has finished initialization.
  ///
  /// Legacy transports complete this after the final acknowledgement from the
  /// client. Request-scoped transports should call [handleInitialized] after
  /// [initialize] and any transport-specific setup have completed.
  Future<InitializedNotification?> get initialized => _initialized.future;
  final Completer<InitializedNotification?> _initialized = Completer();

  /// Whether this server is still active and has completed initialization.
  bool get ready => isActive && _initialized.isCompleted;

  /// The name, current version, and other info to give to the client.
  final Implementation implementation;

  /// Instructions for how to use this server, which are given to the client.
  ///
  /// These may be used in system prompts.
  final String? instructions;

  /// How many times a handler may be rerun for an `input_required` result.
  ///
  /// Used only on revisions before 2026-07-28. Exceeding it is an `-32603`
  /// error. Values below 1 throw a [RangeError].
  final int maxInputRequiredRounds;

  /// The negotiated protocol version.
  ///
  /// Only assigned after [initialize] has been called.
  ///
  /// Inside a 2026-07-28 request handler, reads that request's `_meta`
  /// envelope; setting it throws a [StateError].
  ProtocolVersion get protocolVersion =>
      currentRequestInitialization?.protocolVersion ?? _protocolVersion;
  set protocolVersion(ProtocolVersion value) {
    if (currentRequestInitialization != null) {
      throw StateError(
        'Cannot set connection-wide protocolVersion inside a 2026-07-28 '
        'request handler.',
      );
    }
    _protocolVersion = value;
  }

  late ProtocolVersion _protocolVersion;

  /// [protocolVersion] once [initialize] has assigned it, else `null`.
  ///
  /// The legacy input-required wrap can run for a handler registered before
  /// [initialize], so the shim reads this instead of the late field.
  ProtocolVersion? _inputRequiredProtocolVersion;

  /// The capabilities of the client.
  ///
  /// Only assigned after [initialize] has been called.
  ///
  /// Inside a 2026-07-28 request handler, reads that request's `_meta`
  /// envelope; setting it throws a [StateError].
  ClientCapabilities get clientCapabilities =>
      currentRequestInitialization?.clientCapabilities ?? _clientCapabilities;
  set clientCapabilities(ClientCapabilities value) {
    if (currentRequestInitialization != null) {
      throw StateError(
        'Cannot set connection-wide clientCapabilities inside a 2026-07-28 '
        'request handler.',
      );
    }
    _clientCapabilities = value;
  }

  late ClientCapabilities _clientCapabilities;

  /// Whether this connection can answer requests sent by the server.
  ///
  /// Legacy connections always can. Request-scoped transports set this from
  /// their optional server-request callback before dispatching a message.
  bool _serverRequestsSupported = true;

  late final _LegacyInputRequiredShim _legacyInputRequiredShim =
      _LegacyInputRequiredShim(this);

  /// The client implementation information provided during initialization.
  ///
  /// `null` until [initialize] has been called, and remains `null` when the
  /// client did not declare any implementation information.
  ///
  /// Inside a 2026-07-28 request handler, reads that request's `_meta`
  /// envelope; setting it throws a [StateError].
  Implementation? get clientInfo {
    final requestInit = currentRequestInitialization;
    return requestInit != null ? requestInit.clientInfo : _clientInfo;
  }

  set clientInfo(Implementation? value) {
    if (currentRequestInitialization != null) {
      throw StateError(
        'Cannot set connection-wide clientInfo inside a 2026-07-28 request '
        'handler.',
      );
    }
    _clientInfo = value;
  }

  Implementation? _clientInfo;

  /// Whether this server accepts 2026-07-28 requests in addition to legacy
  /// `initialize`.
  final bool supportRequestScoped;

  late final _DualEraServerAdapter _adapter = _DualEraServerAdapter(this);
  _ServerLifecycle _lifecycle = _ServerLifecycle.uninitialized;
  ProtocolVersion _modernProtocolVersion = ProtocolVersion.v2026_07_28;
  bool _modernInitializeStarted = false;
  Future<void>? _modernInitializing;

  /// The capabilities of this server, which [discover] advertises.
  ///
  /// This can be modified by overriding the [initialize] method.
  final ServerCapabilities capabilities = ServerCapabilities();

  @override
  String get name => implementation.name;

  /// Emits an event any time the client notifies us of a change to the list of
  /// roots it supports.
  ///
  /// If `null` then the client doesn't support these notifications.
  ///
  /// Always `null` on 2026-07-28 and later, which removed
  /// `notifications/roots/list_changed`. See
  /// https://modelcontextprotocol.io/specification/2026-07-28/changelog#major-changes.
  ///
  /// This is a broadcast stream, events are not buffered and only future events
  /// are given.
  Stream<RootsListChangedNotification?>? get rootsListChanged =>
      _rootsListChangedController?.stream;
  StreamController<RootsListChangedNotification?>? _rootsListChangedController;

  /// Serves MCP on `channel`.
  ///
  /// Supports both 2026-07-28 and legacy `initialize` handshakes by default
  /// (see https://modelcontextprotocol.io/specification/2026-07-28/basic/transports).
  /// Set [supportRequestScoped] to `false` to serve legacy `initialize` only.
  MCPServer.fromStreamChannel(
    super.channel, {
    required this.implementation,
    this.instructions,
    super.protocolLogSink,
    this.maxInputRequiredRounds = 8,
    this.supportRequestScoped = true,
  }) {
    if (maxInputRequiredRounds < 1) {
      throw RangeError.range(
        maxInputRequiredRounds,
        1,
        null,
        'maxInputRequiredRounds',
      );
    }
    if (supportRequestScoped) {
      cancellations.listen(_adapter.onCancelled);
    }
    registerRequestHandler(InitializeRequest.methodName, initializeLegacy);

    registerNotificationHandler(
      InitializedNotification.methodName,
      handleInitialized,
    );
  }

  @protected
  @nonVirtual
  @override
  StreamChannel<Map<String, Object?>> adaptChannel(
    StreamChannel<Map<String, Object?>> channel,
  ) => supportRequestScoped ? _adapter.adapt(channel) : channel;

  /// Registers [impl] for [name], and on revisions before 2026-07-28 wraps
  /// the handlers that may answer `input_required` in the legacy shim.
  @override
  void registerRequestHandler<T extends Request?, R extends Result?>(
    String name,
    FutureOr<R> Function(T) impl,
  ) {
    if (!_inputRequiredMethods.contains(name)) {
      return super.registerRequestHandler<T, R>(name, impl);
    }
    super.registerRequestHandler<T, R>(
      name,
      (request) async =>
          await _legacyInputRequiredShim.fulfill(
                name,
                request as WithInputResponses,
                (retry) async => (await impl(retry as T)) as Result,
              )
              as R,
    );
  }

  @override
  Future<void> shutdown() async {
    await super.shutdown();
    await _rootsListChangedController?.close();
    _adapter._clearPending();
  }

  @mustCallSuper
  /// Registers the features available to a client with [initialization].
  ///
  /// Mixins and subclasses should register request handlers and other features
  /// in this method, as well as editing [capabilities].
  ///
  /// Transport-specific initialization, including the legacy MCP initialize
  /// request, is handled separately.
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    if (_lifecycle == _ServerLifecycle.uninitialized) {
      _lifecycle = _ServerLifecycle.external;
    }
    protocolVersion = initialization.protocolVersion;
    _inputRequiredProtocolVersion = protocolVersion;
    clientCapabilities = initialization.clientCapabilities;
    clientInfo = initialization.clientInfo;
    if (clientCapabilities.roots?.listChanged == true &&
        protocolVersion.methodIsValid(
          RootsListChangedNotification.methodName,
        )) {
      _rootsListChangedController =
          StreamController<RootsListChangedNotification?>.broadcast();
      registerNotificationHandler(
        RootsListChangedNotification.methodName,
        _rootsListChangedController!.sink.add,
      );
    }
    // Registering this handler is itself a statement about the lifecycle, so
    // only a server on a request-scoped revision does it. A client probing
    // under the stdio backward compatibility rules would read an answer here
    // as "this connection is modern".
    if (protocolVersion.methodIsValid(DiscoverRequest.methodName)) {
      registerRequestHandler(DiscoverRequest.methodName, discover);
    }
  }

  /// Answers the `server/discover` request with the protocol versions this
  /// server serves, the capabilities [initialize] registered, and the
  /// instructions it was given.
  ///
  /// Only the revisions from [ProtocolVersion.v2026_07_28] on are advertised:
  /// earlier ones are negotiated with the legacy `initialize` handshake, which
  /// this request replaced. A transport that serves a narrower set than this
  /// package implements rejects the versions it does not serve itself, the way
  /// `handleStreamableHttpRequest` does with its own version header check.
  ///
  /// The request-scoped dispatcher fills in the rest of what the schema
  /// requires, `resultType` and the caching hints, and stamps the server's
  /// identity into `_meta`. This only answers the fields that are specific to
  /// discovery. Override it to advertise something else.
  ///
  /// The request has no parameters of its own beyond the `_meta` envelope, and
  /// the per-request context that envelope carries reaches a server through
  /// [initialize] rather than through here, so it is optional the way the other
  /// requests without parameters are.
  ///
  /// https://modelcontextprotocol.io/specification/2026-07-28/server/discover
  FutureOr<DiscoverResult> discover([DiscoverRequest? request]) =>
      DiscoverResult(
        supportedVersions: [
          for (final version in ProtocolVersion.values)
            if (version.methodIsValid(DiscoverRequest.methodName))
              version.versionString,
        ],
        capabilities: advertisedCapabilities,
        instructions: instructions,
      );

  /// The capabilities [discover] advertises.
  ///
  /// On these revisions a client only hears a list change or a resource update
  /// over a `subscriptions/listen` stream it opened with the matching
  /// `promptsListChanged`, `toolsListChanged`, `resourcesListChanged` or
  /// `resourceSubscriptions` filter. [SubscriptionsSupport] acknowledges the
  /// request, and the Streamable HTTP transport routes matching notifications
  /// from that request's server. A server with [SubscriptionsSupport] therefore
  /// advertises the capabilities it registered, and overrides this to do so.
  /// Without that mixin the four bits standing for those notifications come off
  /// here: `listChanged` on each of the three, and `subscribe` on
  /// [ServerCapabilities.resources].
  /// Every other key the server registered is passed through, and
  /// `initializeLegacy` keeps all of them, since the revisions that handshake
  /// negotiates still serve `resources/subscribe` and send the list changes
  /// without a filter.
  @protected
  ServerCapabilities get advertisedCapabilities => ServerCapabilities.fromMap({
    ...capabilities as Map<String, Object?>,
    if (capabilities.prompts case final prompts?)
      Keys.prompts: Prompts.fromMap(
        Map<String, Object?>.from(prompts as Map<String, Object?>)
          ..remove(Keys.listChanged),
      ),
    if (capabilities.resources case final resources?)
      Keys.resources: Resources.fromMap(
        Map<String, Object?>.from(resources as Map<String, Object?>)
          ..remove(Keys.listChanged)
          ..remove(Keys.subscribe),
      ),
    if (capabilities.tools case final tools?)
      Keys.tools: Tools.fromMap(
        Map<String, Object?>.from(tools as Map<String, Object?>)
          ..remove(Keys.listChanged),
      ),
  });

  @mustCallSuper
  /// Handles the initialize request used by legacy MCP protocols.
  ///
  /// Most servers should override [initialize] to register features. Override
  /// this method only to customize legacy protocol negotiation or its wire
  /// response.
  FutureOr<InitializeResult> initializeLegacy(InitializeRequest request) async {
    if (_lifecycle == _ServerLifecycle.modern) {
      throw RpcException.methodNotFound(InitializeRequest.methodName);
    }
    if (_lifecycle == _ServerLifecycle.legacy) {
      throw RpcException(
        error_code.INVALID_REQUEST,
        'The server has already been initialized',
      );
    }

    // If we don't support or understand the version, set it to the latest one
    // that we do support. If the client doesn't support that version they will
    // terminate the connection.
    final clientProtocolVersion = request.protocolVersion;
    final negotiatedProtocolVersion =
        clientProtocolVersion == null || !clientProtocolVersion.isLegacyVersion
            ? ProtocolVersion.lastLegacyVersion
            : clientProtocolVersion;

    late final ClientCapabilities clientCapabilities;
    try {
      clientCapabilities = request.capabilities;
      // The getter validates what the client sent, so this error describes
      // the request and not a bug on this side.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      throw RpcException.invalidParams(
        'The initialize request has invalid capabilities',
      );
    }

    assert(!_initialized.isCompleted);
    _lifecycle = _ServerLifecycle.legacy;
    await initialize(
      MCPServerInitialization(
        protocolVersion: negotiatedProtocolVersion,
        clientCapabilities: clientCapabilities,
        clientInfo: request.clientInfo,
      ),
    );
    return InitializeResult(
      protocolVersion: negotiatedProtocolVersion,
      serverCapabilities: capabilities,
      serverInfo: implementation,
      instructions: instructions,
    );
  }

  /// Completes [initialized].
  ///
  /// Legacy clients call this handler after accepting our [InitializeResult].
  /// Request-scoped transports may call it without a notification after
  /// [initialize] and transport-specific setup have completed.
  ///
  /// The server should not send a response.
  @mustCallSuper
  void handleInitialized([InitializedNotification? notification]) {
    if (!_initialized.isCompleted) {
      _initialized.complete(notification);
    }
  }

  void _attachModernRequest(
    Map<String, Object?> message,
    MCPServerInitialization initialization,
  ) => attachRequestInitialization(message, initialization);

  /// Runs [initialize] once on the first 2026-07-28 request, serializing
  /// concurrent callers and caching any failure.
  Future<void>? _ensureModernInitialized(
    MCPServerInitialization initialization,
  ) {
    if (_modernInitializeStarted) return _modernInitializing;
    _modernInitializeStarted = true;
    // Capture sync throws in the cached future so failed init is never retried.
    return _modernInitializing = Future<void>.sync(
      () => runOutsideRequest(() => initialize(initialization)),
    ).then((_) {
      handleInitialized();
      _modernInitializing = null;
    });
  }

  /// Whether or not the connected client supports roots requests.
  ///
  /// Only safe to call after calling [initialize] on `super` since this
  /// is based on the client capabilities.
  bool get supportsRoots => clientCapabilities.supportsRoots;

  /// Whether or not the connected client supports sampling requests.
  ///
  /// Only safe to call after calling [initialize] on `super` since this
  /// is based on the client capabilities.
  bool get supportsSampling => clientCapabilities.supportsSampling;
}

/// The error for [method] when [protocolVersion] does not have it.
///
/// Only a revision with an `InputRequiredResult` can be pointed at it, and
/// `elicit` also lands here on the revisions before 2025-06-18 added
/// `elicitation/create`.
RpcException _removedMethod(String method, ProtocolVersion protocolVersion) {
  final replacement =
      protocolVersion >= ProtocolVersion.v2026_07_28
          ? ' Ask the client for input with an InputRequiredResult on '
              '${CallToolRequest.methodName}, ${GetPromptRequest.methodName}, '
              'or ${ReadResourceRequest.methodName} instead.'
          : '';
  return RpcException(
    error_code.INTERNAL_ERROR,
    'Protocol version ${protocolVersion.versionString} does not have '
    '$method.$replacement',
  );
}

/// The error a server must return when handling a request needs [capability],
/// which the client did not declare, carrying [required] under
/// `data.requiredCapabilities`.
RpcException _missingClientCapability(
  String capability,
  ClientCapabilities required,
) => RpcException(
  McpErrorCodes.missingRequiredClientCapability,
  'The client did not declare the $capability capability',
  data: {Keys.requiredCapabilities: required},
);

/// The refusal for a client that did not declare `roots`.
RpcException get _missingRoots => _missingClientCapability(
  'roots',
  ClientCapabilities(roots: RootsCapabilities()),
);

/// The refusal for a client that did not declare `sampling`.
RpcException get _missingSampling => _missingClientCapability(
  'sampling',
  ClientCapabilities(sampling: SamplingCapability()),
);

/// The refusal for a client whose `sampling` left out `tools`.
RpcException get _missingSamplingTools => _missingClientCapability(
  'sampling.tools',
  ClientCapabilities(sampling: SamplingCapability(tools: {})),
);

/// The refusal for a client that did not declare `elicitation.form`.
RpcException get _missingFormElicitation => _missingClientCapability(
  'elicitation.form',
  ClientCapabilities(elicitation: ElicitationCapability(form: {})),
);

/// The refusal for a client that did not declare `elicitation.url`.
RpcException get _missingUrlElicitation => _missingClientCapability(
  'elicitation.url',
  ClientCapabilities(elicitation: ElicitationCapability(url: {})),
);

/// The client capability reads a server makes, on the capabilities themselves
/// so that [handleRequestScopedMessage] can make them without a server.
///
/// [MCPServer] and [ElicitationRequestSupport] expose and document all of
/// these but [supportsSamplingTools], which only the input request guard
/// needs.
extension on ClientCapabilities {
  bool get supportsRoots => roots != null;

  bool get supportsSampling => sampling != null;

  /// Whether or not the client can answer a sampling request carrying `tools`
  /// or `toolChoice`.
  bool get supportsSamplingTools => sampling?.tools != null;

  bool get supportsFormElicitation {
    final elicitation = this.elicitation;
    if (elicitation == null) return false;
    return elicitation.form != null ||
        (elicitation as Map<String, Object?>).isEmpty;
  }

  bool get supportsUrlElicitation => elicitation?.url != null;
}

/// Connection negotiation mode for [MCPServer]:
/// - [uninitialized]: awaiting either legacy `initialize` or a 2026-07-28
///   request.
/// - [legacy]: locked into pre-2026-07-28 `initialize` session mode.
/// - [modern]: locked into 2026-07-28+ per-request `_meta` envelope mode.
/// - [external]: driven externally (e.g. [handleRequestScopedMessage]);
///   [_DualEraServerAdapter] passes frames through untouched.
enum _ServerLifecycle { uninitialized, legacy, modern, external }

/// Adapts a stream channel to support both legacy `initialize` handshakes and
/// 2026-07-28 `_meta`-enveloped requests.
final class _DualEraServerAdapter {
  _DualEraServerAdapter(this.server);

  static const Duration _eofGracePeriod = Duration(seconds: 10);

  final MCPServer server;

  /// In-flight 2026-07-28 requests keyed by wire ID, for finalizing responses.
  final _pendingModernRequests =
      <Object, ({String method, MCPServerInitialization initialization})>{};

  /// Request IDs currently queued behind first-request `initialize()`.
  final _heldRequestIds = <Object>{};

  /// Request IDs cancelled while queued behind `initialize()`.
  final _cancelledHeldRequestIds = <Object>{};

  late StreamController<Map<String, Object?>> _toPeer;

  void onCancelled(CancelledNotification notification) {
    final Object? id = notification.requestId;
    if (id != null) _cancelId(id);
  }

  void _cancelId(Object id) {
    _pendingModernRequests.remove(id);
    if (_heldRequestIds.contains(id)) {
      _cancelledHeldRequestIds.add(id);
    }
  }

  void _clearPending() {
    _pendingModernRequests.clear();
    _heldRequestIds.clear();
    _cancelledHeldRequestIds.clear();
  }

  StreamChannel<Map<String, Object?>> adapt(
    StreamChannel<Map<String, Object?>> channel,
  ) {
    var inputClosed = false;
    var pendingDispatches = 0;
    Timer? eofGraceTimer;
    late final StreamSubscription<Map<String, Object?>> subscription;

    void maybeCloseToPeer() {
      if (pendingDispatches == 0) {
        eofGraceTimer?.cancel();
        eofGraceTimer = null;
        if (inputClosed && !_toPeer.isClosed) {
          unawaited(_toPeer.close());
        }
      } else if (inputClosed && !_toPeer.isClosed) {
        eofGraceTimer ??= Timer(_eofGracePeriod, () {
          if (!_toPeer.isClosed) unawaited(_toPeer.close());
        });
      }
    }

    // Subscribe lazily so `MCPBase` finishes setup before frames arrive; use
    // sync delivery so `notifications/cancelled` precedes handler microtasks.
    _toPeer = StreamController<Map<String, Object?>>(
      sync: true,
      onListen: () {
        subscription = channel.stream.listen(
          (message) {
            final dispatch = _handleIncoming(message, channel.sink, _toPeer);
            if (dispatch != null) {
              pendingDispatches++;
              dispatch.whenComplete(() {
                pendingDispatches--;
                maybeCloseToPeer();
              });
            }
          },
          onError: _toPeer.addError,
          onDone: () {
            inputClosed = true;
            maybeCloseToPeer();
          },
        );
      },
      onCancel: () {
        eofGraceTimer?.cancel();
        eofGraceTimer = null;
        return subscription.cancel();
      },
    );

    final sink = StreamSinkTransformer<
      Map<String, Object?>,
      Map<String, Object?>
    >.fromHandlers(handleData: _handleOutgoing).bind(channel.sink);

    return StreamChannel.withCloseGuarantee(_toPeer.stream, sink);
  }

  Future<void>? _handleIncoming(
    Map<String, Object?> message,
    StreamSink<Map<String, Object?>> wireSink,
    StreamController<Map<String, Object?>> toPeer,
  ) {
    if (server._lifecycle != _ServerLifecycle.uninitialized &&
        server._lifecycle != _ServerLifecycle.modern) {
      toPeer.add(message);
      return null;
    }

    final object = JsonRpc2Object.fromMap(message);
    if (object.kind == JsonRpc2Kind.response) {
      toPeer.add(message);
      return null;
    }

    final method = message[Keys.method];
    if (message[Keys.jsonrpc] != '2.0' || method is! String) {
      toPeer.add(message);
      return null;
    }

    if (object.kind == JsonRpc2Kind.notification) {
      if (method == InitializedNotification.methodName &&
          server._lifecycle == _ServerLifecycle.uninitialized) {
        // Drop premature `notifications/initialized` so it can't skip setup.
        return null;
      }
      if (method == CancelledNotification.methodName) {
        final params = message[Keys.params];
        if (params is Map<String, Object?>) {
          final requestId = params[Keys.requestId];
          if (requestId is String || requestId is num) {
            _cancelId(requestId!);
          }
        }
      }
      if (server._lifecycle == _ServerLifecycle.modern &&
          methodOutsideRevision(server._modernProtocolVersion, method)) {
        return null;
      }
      toPeer.add(message);
      return null;
    }

    final id = object.id;
    final isModernProbe =
        method == DiscoverRequest.methodName ||
        _hasRequestEnvelopeKeys(message);
    if (id == null) {
      if (server._lifecycle == _ServerLifecycle.modern ||
          (method != InitializeRequest.methodName && isModernProbe)) {
        if (server.isActive) {
          wireSink.add(
            RpcException(
              error_code.INVALID_REQUEST,
              'The request id must not be null',
            ).serialize(message),
          );
        }
        return null;
      }
      toPeer.add(message);
      return null;
    }
    if (id is! String && id is! num) {
      toPeer.add(message);
      return null;
    }

    if (server._lifecycle == _ServerLifecycle.modern) {
      return _dispatchModern(message, id, method, wireSink, toPeer);
    }
    if (method != InitializeRequest.methodName && isModernProbe) {
      return _dispatchModern(message, id, method, wireSink, toPeer);
    }
    toPeer.add(message);
    return null;
  }

  Future<void>? _dispatchModern(
    Map<String, Object?> message,
    Object id,
    String method,
    StreamSink<Map<String, Object?>> wireSink,
    StreamController<Map<String, Object?>> toPeer,
  ) {
    // Reject removed methods with -32601 before requiring a `_meta` envelope.
    if (server._lifecycle == _ServerLifecycle.modern &&
        methodOutsideRevision(server._modernProtocolVersion, method)) {
      if (server.isActive) {
        wireSink.add(RpcException.methodNotFound(method).serialize(message));
      }
      return null;
    }

    final MCPServerInitialization initialization;
    final ProtocolVersion protocolVersion;
    try {
      final head = parseRequestEnvelopeHead(message);
      final parsedVersion = ProtocolVersion.tryParse(head.protocolVersion);
      if (parsedVersion == null ||
          !supportedRequestScopedVersions.contains(parsedVersion)) {
        throw unsupportedProtocolVersionError(head.protocolVersion);
      }
      protocolVersion = parsedVersion;
      final context = parseRequestEnvelopeContext(head.meta);
      if (methodOutsideRevision(protocolVersion, method)) {
        throw RpcException.methodNotFound(method);
      }
      initialization = MCPServerInitialization(
        protocolVersion: protocolVersion,
        clientCapabilities: context.clientCapabilities,
        clientInfo: context.clientInfo,
        logLevel: context.logLevel,
      );
    } on RpcException catch (error) {
      if (server.isActive) wireSink.add(error.serialize(message));
      return null;
    }

    if (_heldRequestIds.contains(id) ||
        _pendingModernRequests.containsKey(id)) {
      if (server.isActive) {
        wireSink.add(
          RpcException(
            error_code.INVALID_REQUEST,
            'Duplicate in-flight request id: $id',
          ).serialize(message),
        );
      }
      return null;
    }

    if (server._lifecycle == _ServerLifecycle.uninitialized) {
      server._lifecycle = _ServerLifecycle.modern;
      server._serverRequestsSupported = false;
    }
    server._modernProtocolVersion = protocolVersion;

    final initializing = server._ensureModernInitialized(initialization);
    if (initializing == null) {
      _deliverModern(message, id, method, initialization, toPeer);
      return null;
    }

    _heldRequestIds.add(id);
    return initializing.then(
      (_) {
        _heldRequestIds.remove(id);
        final cancelled = _cancelledHeldRequestIds.remove(id);
        if (!cancelled && server.isActive) {
          _deliverModern(message, id, method, initialization, toPeer);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _heldRequestIds.remove(id);
        _cancelledHeldRequestIds.remove(id);
        if (server.isActive) {
          final rpcError =
              error is RpcException
                  ? error
                  : RpcException(
                    error_code.INTERNAL_ERROR,
                    'The server failed to initialize',
                  );
          wireSink.add(rpcError.serialize(message));
        }
      },
    );
  }

  void _deliverModern(
    Map<String, Object?> message,
    Object id,
    String method,
    MCPServerInitialization initialization,
    StreamController<Map<String, Object?>> toPeer,
  ) {
    _pendingModernRequests[id] = (
      method: method,
      initialization: initialization,
    );
    server._attachModernRequest(message, initialization);
    toPeer.add(message);
  }

  void _handleOutgoing(
    Map<String, Object?> data,
    EventSink<Map<String, Object?>> outerSink,
  ) {
    if (server._lifecycle != _ServerLifecycle.modern) {
      outerSink.add(data);
      return;
    }
    final object = JsonRpc2Object.fromMap(data);
    switch (object.kind) {
      case JsonRpc2Kind.response:
        final pending = _pendingModernRequests.remove(object.id);
        if (pending == null) {
          outerSink.add(data);
          return;
        }
        _deliverFinalizedResponse(
          data,
          requestId: object.id,
          method: pending.method,
          initialization: pending.initialization,
          serverImplementation: server.implementation,
          deliver: outerSink.add,
        );
      case JsonRpc2Kind.notification:
        final method = object.method;
        if (method == SubscriptionsAcknowledgedNotification.methodName) {
          outerSink.add(data);
          return;
        }
        if (listenStreamNotifications.contains(method)) {
          final params = data[Keys.params];
          final meta =
              params is Map<String, Object?> ? params[Keys.meta] : null;
          if (meta is Map<String, Object?> &&
              meta.containsKey(Keys.subscriptionIdMeta)) {
            outerSink.add(data);
            return;
          }
          if (server case final SubscriptionsSupport subscriptions) {
            for (final entry in subscriptions._subscriptions.entries) {
              if (entry.value.isActive() &&
                  selectsSubscriptionNotification(
                    entry.value.accepted,
                    data,
                    resourceSubscriptions: entry.value.resourceUris,
                  )) {
                outerSink.add(withSubscriptionId(data, entry.key as Object));
              }
            }
          }
          return;
        }
        if (method != null &&
            methodOutsideRevision(server._modernProtocolVersion, method)) {
          return;
        }
        outerSink.add(data);
      case JsonRpc2Kind.request:
        final id = object.id;
        // Defer via microtask so `Peer` registers the request ID before
        // receiving the synthetic error response.
        scheduleMicrotask(() {
          if (!_toPeer.isClosed) {
            _toPeer.add(
              _errorResponse(
                id,
                'Server to client requests are not supported on protocol '
                'version ${server._modernProtocolVersion.versionString}',
              ),
            );
          }
        });
    }
  }
}

bool _hasRequestEnvelopeKeys(Map<String, Object?> message) {
  final params = message[Keys.params];
  if (params is! Map<String, Object?>) return false;
  final meta = params[Keys.meta];
  if (meta is! Map<String, Object?>) return false;
  return meta.containsKey(Keys.protocolVersionMeta) ||
      meta.containsKey(Keys.clientCapabilitiesMeta) ||
      meta.containsKey(Keys.clientInfoMeta) ||
      meta.containsKey(Keys.logLevelMeta);
}
