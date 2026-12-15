// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:collection/collection.dart';
import 'package:json_rpc_2/json_rpc_2.dart';

import '../api/api.dart';
import '../shared.dart';
import 'constants.dart';

/// Protocol revisions that use per-request `_meta` envelopes.
const supportedRequestScopedVersions = {ProtocolVersion.v2026_07_28};

/// Notification methods routed to `subscriptions/listen` streams on
/// 2026-07-28.
///
/// See https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http.
const listenStreamNotifications = {
  ToolListChangedNotification.methodName,
  PromptListChangedNotification.methodName,
  ResourceListChangedNotification.methodName,
  ResourceUpdatedNotification.methodName,
};

/// Returns whether [notification] matches [filter].
///
/// If [resourceSubscriptions] is provided, `notifications/resources/updated`
/// URIs are looked up in it instead of scanning [filter].
bool selectsSubscriptionNotification(
  SubscriptionFilter? filter,
  Map<String, Object?> notification, {
  Set<String>? resourceSubscriptions,
}) => switch (notification[Keys.method]) {
  ToolListChangedNotification.methodName => filter?.toolsListChanged == true,
  PromptListChangedNotification.methodName =>
    filter?.promptsListChanged == true,
  ResourceListChangedNotification.methodName =>
    filter?.resourcesListChanged == true,
  ResourceUpdatedNotification.methodName => switch (notification[Keys.params]) {
    final Map<String, Object?> params => switch (resourceSubscriptions) {
      final Set<String> uris => uris.contains(params[Keys.uri]),
      null => filter?.resourceSubscriptions?.contains(params[Keys.uri]) == true,
    },
    _ => false,
  },
  _ => false,
};

/// Returns a copy of [notification] with [subscriptionId] in `params._meta`.
Map<String, Object?> withSubscriptionId(
  Map<String, Object?> notification,
  Object? subscriptionId,
) {
  final params = notification[Keys.params];
  final paramsMap = params is Map<String, Object?> ? params : null;
  final meta = paramsMap?[Keys.meta];
  return {
    ...notification,
    Keys.params: {
      ...?paramsMap,
      Keys.meta: MetaWithSubscriptionId.fromMap({
        if (meta is Map<String, Object?>) ...meta,
        Keys.subscriptionIdMeta: subscriptionId,
      }),
    },
  };
}

/// Returns a copy of [params] with `_meta` envelope fields from
/// [initialization].
///
/// Existing keys in `params._meta` win unless [overrideIdentity] is true, in
/// which case `protocolVersion`, `clientCapabilities`, and `clientInfo` from
/// [initialization] take precedence.
Map<String, Object?> withRequestEnvelopeParams(
  Map<String, Object?>? params,
  MCPServerInitialization initialization, {
  bool overrideIdentity = false,
}) {
  final rawMeta = params?[Keys.meta];
  final existingMeta = switch (rawMeta) {
    final Map<String, Object?> meta => meta,
    final Map meta => meta.cast<String, Object?>(),
    _ => null,
  };
  final identity = <String, Object?>{
    Keys.protocolVersionMeta: initialization.protocolVersion.versionString,
    Keys.clientCapabilitiesMeta: initialization.clientCapabilities,
    if (initialization.clientInfo != null)
      Keys.clientInfoMeta: initialization.clientInfo,
  };
  return <String, Object?>{
    ...?params,
    Keys.meta: <String, Object?>{
      if (!overrideIdentity) ...identity,
      if (initialization.logLevel != null)
        Keys.logLevelMeta: initialization.logLevel!.name,
      ...?existingMeta,
      if (overrideIdentity) ...identity,
    },
  };
}

/// Parses [version] as a supported request-scoped [ProtocolVersion].
///
/// Throws an [RpcException] if [version] is unsupported.
ProtocolVersion parseSupportedRequestScopedVersion(String version) {
  final parsed = ProtocolVersion.tryParse(version);
  if (parsed == null || !supportedRequestScopedVersions.contains(parsed)) {
    throw unsupportedProtocolVersionError(version);
  }
  return parsed;
}

/// Extracts `params`, `_meta`, and `protocolVersion` from [message].
///
/// Throws [RpcException.invalidParams] if any are missing or invalid.
({
  Map<String, Object?> params,
  Map<String, Object?> meta,
  String protocolVersion,
})
parseRequestEnvelopeHead(Map<String, Object?> message) {
  final params = message[Keys.params];
  final meta = params is Map<String, Object?> ? params[Keys.meta] : null;
  if (params is! Map<String, Object?> || meta is! Map<String, Object?>) {
    throw RpcException.invalidParams(
      'The request requires a params.${Keys.meta} envelope object',
    );
  }
  final bodyVersion = meta[Keys.protocolVersionMeta];
  if (bodyVersion is! String) {
    throw RpcException.invalidParams(
      'The envelope requires a ${Keys.protocolVersionMeta} String',
    );
  }
  return (params: params, meta: meta, protocolVersion: bodyVersion);
}

/// Extracts client capabilities, info, and log level from [meta] into an
/// [MCPServerInitialization] for [protocolVersion].
///
/// Throws [RpcException.invalidParams] if any field is missing or invalid.
MCPServerInitialization parseRequestEnvelopeContext(
  Map<String, Object?> meta,
  ProtocolVersion protocolVersion,
) {
  final capabilities = meta[Keys.clientCapabilitiesMeta];
  if (capabilities is! Map<String, Object?>) {
    throw RpcException.invalidParams(
      'The envelope requires a ${Keys.clientCapabilitiesMeta} object',
    );
  }
  late final ClientCapabilities clientCapabilities;
  try {
    clientCapabilities = ClientCapabilities.fromMap(capabilities);
    // Malformed wire input, not a local bug.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientCapabilitiesMeta} contains an invalid '
      'extension identifier',
    );
  }
  for (final key in const [
    Keys.experimental,
    Keys.roots,
    Keys.sampling,
    Keys.elicitation,
  ]) {
    if (capabilities[key] is! Map<String, Object?>?) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientCapabilitiesMeta}.$key must be an object',
      );
    }
  }
  final roots = capabilities[Keys.roots] as Map<String, Object?>?;
  if (roots != null && roots[Keys.listChanged] is! bool?) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.roots}.'
      '${Keys.listChanged} must be a boolean',
    );
  }
  final rawClientInfo = meta[Keys.clientInfoMeta];
  if (rawClientInfo is! Map<String, Object?>?) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientInfoMeta} must be an object',
    );
  }
  if (rawClientInfo != null &&
      (rawClientInfo[Keys.name] is! String ||
          rawClientInfo[Keys.version] is! String)) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientInfoMeta} requires String ${Keys.name} and '
      '${Keys.version} fields',
    );
  }
  final rawLogLevel = meta[Keys.logLevelMeta];
  LoggingLevel? logLevel;
  if (rawLogLevel != null) {
    if (rawLogLevel is String) {
      logLevel = LoggingLevel.values.firstWhereOrNull(
        (level) => level.name == rawLogLevel,
      );
    }
    if (logLevel == null) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.logLevelMeta} was "$rawLogLevel", which is not '
        'one of the logging levels: '
        '${LoggingLevel.values.map((level) => level.name).join(', ')}',
      );
    }
  }
  return MCPServerInitialization(
    protocolVersion: protocolVersion,
    clientCapabilities: clientCapabilities,
    clientInfo:
        rawClientInfo == null ? null : Implementation.fromMap(rawClientInfo),
    logLevel: logLevel,
  );
}

/// Builds an [RpcException] for an unsupported [requestedVersion].
RpcException unsupportedProtocolVersionError(String requestedVersion) =>
    RpcException(
      McpErrorCodes.unsupportedProtocolVersion,
      'Unsupported protocol version',
      data: {
        Keys.supported: [
          for (final supported in supportedRequestScopedVersions)
            supported.versionString,
        ],
        Keys.requested: requestedVersion,
      },
    );
