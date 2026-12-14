// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import '../../environment/environment.dart';
import '../../environment/finding.dart';
import '../../process.dart';
import 'metadata.dart';
import 'runtime.dart';

/// The environments of conversations with Antigravity and other agents built
/// on its runtime.
///
/// The runtime is asked about a conversation with its `agentapi` tool, which
/// is on the path of the commands that an agent runs. The tool talks to the
/// running agent, so it fails where it can't reach it, such as in a sandbox
/// without network access.
final class AntigravityEnvironmentSource extends EnvironmentSource {
  final Map<String, String> _environment;
  final ProcessRunner _runProcess;

  /// Creates a source that runs `agentapi` with [runProcess], which defaults
  /// to starting a process, and that detects the current conversation from
  /// [environment], which defaults to [Platform.environment].
  AntigravityEnvironmentSource({
    Map<String, String>? environment,
    ProcessRunner? runProcess,
  }) : _environment = environment ?? Platform.environment,
       _runProcess = runProcess ?? defaultProcessRunner;

  @override
  String? get currentConversationId => activeConversationId(_environment);

  @override
  Future<AgentEnvironment> loadEnvironment(String conversationId) async =>
      switch (await _loadMetadata(conversationId)) {
        Known(value: final metadata) => AgentEnvironment(
          conversationId: conversationId,
          identity: metadata.identity,
          workspacePaths: metadata.workspacePaths,
          tools: metadata.tools,
          inheritsUserCustomizations: metadata.inheritsUserCustomizations,
        ),
        // Without the metadata, nothing is known, for the same reason.
        final Unknown unknown => AgentEnvironment(
          conversationId: conversationId,
          identity: unknown,
          workspacePaths: unknown,
          tools: unknown,
          inheritsUserCustomizations: unknown,
        ),
      };

  /// Asks the runtime for the metadata of [conversationId].
  Future<Finding<ConversationMetadata>> _loadMetadata(
    String conversationId,
  ) async {
    final ProcessResult result;
    try {
      result = await _runProcess(_agentapi, [_metadataCommand, conversationId]);
    } on ProcessException catch (e) {
      return Unknown("can't run `$_agentapi`: ${e.message}");
    }
    // The tool reports an error from the runtime in its output, which says
    // more than its exit code, so only output that's missing is a failure
    // of the tool.
    final output = '${result.stdout}';
    if (output.trim().isEmpty) {
      return Unknown(
        '`$_agentapi $_metadataCommand` printed nothing '
        '(exit code ${result.exitCode})',
      );
    }
    return ConversationMetadata.parse(output);
  }
}

/// The runtime's tool for talking to the running agent.
const _agentapi = 'agentapi';

/// The command of [_agentapi] that prints a conversation's metadata.
const _metadataCommand = 'get-conversation-metadata';
