// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:collection/collection.dart';
import 'package:json_rpc_2/json_rpc_2.dart';

import '../api/api.dart';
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
  Object subscriptionId,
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

/// Extracts client capabilities, info, and log level from [meta].
///
/// Throws [RpcException.invalidParams] if any field is missing or invalid.
({
  ClientCapabilities clientCapabilities,
  Implementation? clientInfo,
  LoggingLevel? logLevel,
})
parseRequestEnvelopeContext(Map<String, Object?> meta) {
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
  _validateClientCapabilityFields(capabilities);
  final rawClientInfo = meta[Keys.clientInfoMeta];
  if (rawClientInfo != null) {
    _validateClientInfo(rawClientInfo);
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
      final formatted = switch (rawLogLevel) {
        String() || num() || bool() => '"$rawLogLevel"',
        List() => 'a JSON array',
        Map() => 'a JSON object',
        _ => '${rawLogLevel.runtimeType}',
      };
      throw RpcException.invalidParams(
        'The envelope ${Keys.logLevelMeta} was $formatted, which is not '
        'one of the logging levels: '
        '${LoggingLevel.values.map((level) => level.name).join(', ')}',
      );
    }
  }
  return (
    clientCapabilities: clientCapabilities,
    clientInfo:
        rawClientInfo is Map<String, Object?>
            ? Implementation.fromMap(rawClientInfo)
            : null,
    logLevel: logLevel,
  );
}

void _validateClientCapabilityFields(Map<String, Object?> capabilities) {
  final experimental = capabilities[Keys.experimental];
  if (experimental != null && experimental is! Map<String, Object?>) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.experimental} must '
      'be an object',
    );
  }
  final roots = capabilities[Keys.roots];
  if (roots != null) {
    if (roots is! Map<String, Object?>) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.roots} must be an '
        'object',
      );
    }
    final listChanged = roots[Keys.listChanged];
    if (listChanged != null && listChanged is! bool) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.roots}.'
        '${Keys.listChanged} must be a boolean',
      );
    }
  }
  final sampling = capabilities[Keys.sampling];
  if (sampling != null) {
    if (sampling is! Map<String, Object?>) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.sampling} must be '
        'an object',
      );
    }
    for (final key in [Keys.context, Keys.tools]) {
      final value = sampling[key];
      if (value != null && value is! Map<String, Object?>) {
        throw RpcException.invalidParams(
          'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.sampling}.$key '
          'must be an object',
        );
      }
    }
  }
  final elicitation = capabilities[Keys.elicitation];
  if (elicitation != null) {
    if (elicitation is! Map<String, Object?>) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.elicitation} must '
        'be an object',
      );
    }
    for (final key in [Keys.form, Keys.url]) {
      final value = elicitation[key];
      if (value != null && value is! Map<String, Object?>) {
        throw RpcException.invalidParams(
          'The envelope ${Keys.clientCapabilitiesMeta}.${Keys.elicitation}.'
          '$key must be an object',
        );
      }
    }
  }
}

void _validateClientInfo(Object clientInfo) {
  if (clientInfo is! Map<String, Object?>) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientInfoMeta} must be an object',
    );
  }
  if (clientInfo[Keys.name] is! String || clientInfo[Keys.version] is! String) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientInfoMeta} requires String '
      '${Keys.name} and ${Keys.version} fields',
    );
  }
  for (final key in [Keys.title, Keys.description, Keys.websiteUrl]) {
    final value = clientInfo[key];
    if (value != null && value is! String) {
      throw RpcException.invalidParams(
        'The envelope ${Keys.clientInfoMeta}.$key must be a String',
      );
    }
  }
  final icons = clientInfo[Keys.icons];
  if (icons != null && icons is! List) {
    throw RpcException.invalidParams(
      'The envelope ${Keys.clientInfoMeta}.${Keys.icons} must be a List',
    );
  }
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
