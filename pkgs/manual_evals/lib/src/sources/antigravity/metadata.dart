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
    final subagent = switch (_json['subagentSpec']) {
      final Map<String, Object?> specification => specification,
      _ => const <String, Object?>{},
    };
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
}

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
