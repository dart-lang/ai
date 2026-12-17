// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import '../../environment/environment.dart';
import '../../environment/finding.dart';
import '../../text.dart';

/// What the Antigravity runtime records about a conversation, as printed by
/// `agentapi get-conversation-metadata`.
///
/// The format isn't documented and has changed, so each part is read as a
/// [Finding], which is [Unknown] when the metadata doesn't have the shape
/// that's expected.
extension type ConversationMetadata._(Map<String, Object?> _json) {
  /// Reads the [output] of `agentapi get-conversation-metadata`.
  ///
  /// The metadata is [Unknown] if the runtime reported an error, such as not
  /// knowing the conversation, or if [output] isn't understood.
  static Finding<ConversationMetadata> parse(String output) {
    final Object? json;
    try {
      json = jsonDecode(output);
    } on FormatException {
      return const Unknown("the runtime's response isn't JSON");
    }
    return switch (json) {
      {'error': final String error} when error.isNotEmpty => Unknown(
        'the runtime reported an error: ${oneLine(error)}',
      ),
      {
        'response': {
          'conversationMetadata': {
            'metadata': final Map<String, Object?> metadata,
          },
        },
      } =>
        Known(
          ConversationMetadata._(metadata),
          Evidence.reportedByAgentRuntime,
        ),
      _ => const Unknown("the runtime's response has no conversation metadata"),
    };
  }

  /// Which conversation this is.
  ///
  /// Every conversation has a root, so metadata without one isn't in the
  /// expected shape, and the identity is [Unknown].
  Finding<ConversationIdentity> get identity {
    final rootId = _text(_json, 'rootConversationId');
    if (rootId == null) {
      return const Unknown('the metadata has no `rootConversationId`');
    }
    // Only a subagent has a specification.
    final subagent = _object(_json['subagentSpec']);
    final model = _text(subagent, 'model');
    return Known(
      ConversationIdentity(
        rootId: rootId,
        parentId: _text(_json, 'parentConversationId'),
        createdAt: DateTime.tryParse(_text(_json, 'createdAt') ?? ''),
        agentType: _text(subagent, 'typeName'),
        role: _text(subagent, 'role'),
        model: model == _unspecifiedModel ? null : model,
      ),
      Evidence.reportedByAgentRuntime,
    );
  }

  /// The paths of the workspaces the conversation was started with.
  ///
  /// The runtime records workspaces as URIs. One that isn't a plain `file:`
  /// URI is kept as it is.
  Finding<List<String>> get workspacePaths => switch (_json['workspaceUris']) {
    final List<Object?> uris when uris.every((uri) => uri is String) => Known([
      for (final uri in uris.cast<String>()) _filePath(uri),
    ], Evidence.reportedByAgentRuntime),
    _ => const Unknown('the metadata has no list of `workspaceUris`'),
  };

  /// The names of the tools that the conversation's agent was given.
  ///
  /// The runtime lists every tool of an agent, so a list that's missing or
  /// empty isn't in the expected shape, and the tools are [Unknown].
  Finding<List<String>> get tools => switch (_agentConfig) {
    null => _noAgentConfig,
    {'mixinConfig': {'tools': [_, ...] && final List<Object?> tools}}
        when tools.every((tool) => _text(_object(tool), 'name') != null) =>
      Known([
        for (final tool in tools) _text(_object(tool), 'name')!,
      ], Evidence.reportedByAgentRuntime),
    _ => const Unknown("the agent's configuration doesn't list its tools"),
  };

  /// For each kind of customization, the scopes that the conversation's
  /// agent picks customizations up from.
  ///
  /// A kind that says whether it inherits picks them up from every scope, or
  /// from none. A kind that doesn't say follows the configuration's
  /// inheritance mode. A kind that's disabled picks up nothing. A mode that
  /// isn't one of the known ones makes this [Unknown].
  Finding<Map<CustomizationKind, Set<CustomizationScope>>>
  get inheritedCustomizations {
    final config = _agentConfig;
    if (config == null) return _noAgentConfig;
    final discovery = config['customizationDiscovery'];
    if (discovery is! Map<String, Object?>) {
      return const Unknown(
        "the agent's configuration has no `customizationDiscovery`",
      );
    }
    final mode = _text(discovery, 'inheritanceMode') ?? _unspecifiedMode;
    final scopesOfMode = _scopesOfModes[mode];
    if (scopesOfMode == null) {
      return Unknown("the inheritance mode `$mode` isn't known");
    }
    final enablement = _object(discovery['kindEnablement']);

    Set<CustomizationScope> scopes(CustomizationKind kind) {
      final (:discoveryKey, :enablementKey) = _keys(kind);
      if (enablement[enablementKey] == false) return const {};
      // The runtime calls this `inheritUser`, but it's about every scope.
      return switch (_object(discovery[discoveryKey])['inheritUser']) {
        true => _everyScope,
        false => const {},
        _ => scopesOfMode,
      };
    }

    return Known({
      for (final kind in CustomizationKind.values) kind: scopes(kind),
    }, Evidence.reportedByAgentRuntime);
  }

  /// The configuration of the conversation's agent, if the runtime reports
  /// it.
  ///
  /// It does for subagents, but not for conversations that the user started.
  Map<String, Object?>? get _agentConfig => switch (_json) {
    {'staticConfig': {'agentConfig': final Map<String, Object?> config}} =>
      config,
    _ => null,
  };
}

const _noAgentConfig = Unknown(
  "the runtime didn't report the agent's configuration",
);

/// The prefix of the names of the runtime's inheritance modes.
const _modePrefix = 'CUSTOMIZATION_INHERITANCE_MODE_';

/// The inheritance mode of a configuration that doesn't choose one.
const _unspecifiedMode = '${_modePrefix}UNSPECIFIED';

const _everyScope = {...CustomizationScope.values};

/// For each of the runtime's inheritance modes, the scopes that a kind of
/// customization that follows it picks customizations up from.
const _scopesOfModes = {
  _unspecifiedMode: _everyScope,
  '${_modePrefix}ALL': _everyScope,
  '${_modePrefix}NONE': <CustomizationScope>{},
  '${_modePrefix}REPO_AND_ORG': {
    CustomizationScope.workspace,
    CustomizationScope.organization,
  },
  '${_modePrefix}ORG_ONLY': {CustomizationScope.organization},
};

/// The names the runtime gives [kind]: the key of its configuration in
/// `customizationDiscovery`, and its key in `kindEnablement`.
({String discoveryKey, String enablementKey}) _keys(
  CustomizationKind kind,
) => switch (kind) {
  CustomizationKind.skills => (discoveryKey: 'skills', enablementKey: 'skill'),
  CustomizationKind.plugins => (
    discoveryKey: 'plugins',
    enablementKey: 'plugin',
  ),
  CustomizationKind.rules => (discoveryKey: 'rules', enablementKey: 'rule'),
  CustomizationKind.agents => (discoveryKey: 'agents', enablementKey: 'agent'),
  // The runtime's name for enabling hooks is plural, unlike the others.
  CustomizationKind.hooks => (discoveryKey: 'hooks', enablementKey: 'hooks'),
  CustomizationKind.mcpServers => (discoveryKey: 'mcp', enablementKey: 'mcp'),
};

/// [json] if it's a JSON object, and otherwise an empty one.
Map<String, Object?> _object(Object? json) => switch (json) {
  final Map<String, Object?> object => object,
  _ => const {},
};

/// The value the runtime gives a model that wasn't chosen.
const _unspecifiedModel = 'MODEL_UNSPECIFIED';

/// The text of the field [key] of [json], or `null` if it has none.
///
/// The runtime writes a field without a value as an empty string.
String? _text(Map<String, Object?> json, String key) => switch (json[key]) {
  final String text when text.isNotEmpty => text,
  _ => null,
};

/// The path that [uri] is for, if it's a `file:` URI for a local path, and
/// otherwise [uri].
String _filePath(String uri) => switch (Uri.tryParse(uri)) {
  final Uri parsed
      when parsed.isScheme('file') &&
          parsed.host.isEmpty &&
          !parsed.hasQuery &&
          !parsed.hasFragment =>
    parsed.toFilePath(),
  _ => uri,
};
