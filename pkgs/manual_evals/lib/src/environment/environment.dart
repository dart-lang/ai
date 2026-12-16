// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'finding.dart';

/// What is known about the environment that a conversation ran in.
final class const AgentEnvironment({
  /// The ID of the conversation.
  required final String conversationId,

  /// Which conversation this is.
  required final Finding<ConversationIdentity> identity,

  /// The paths of the workspaces the conversation was started with.
  required final Finding<List<String>> workspacePaths,

  /// The names of the tools that the conversation's agent was given.
  required final Finding<List<String>> tools,

  /// For each kind of customization, the scopes that the conversation's
  /// agent picks customizations up from.
  ///
  /// An agent that picks them up from fewer scopes is more isolated: what it
  /// does depends less on whose machine and which workspace it runs in.
  required final Finding<Map<CustomizationKind, Set<CustomizationScope>>>
  inheritedCustomizations,
}) {
  /// Why nothing is known about the conversation, if that's so: the reason
  /// that each part is unknown, without repeats.
  ///
  /// This is empty if any part is known. There is often one reason for all
  /// the parts, such as the agent's runtime not knowing the conversation.
  List<String> get reasonsNothingIsKnown {
    final reasons = <String>{};
    for (final part in <Finding<Object>>[
      identity,
      workspacePaths,
      tools,
      inheritedCustomizations,
    ]) {
      switch (part) {
        case Unknown(:final reason):
          reasons.add(reason);
        case Known():
          return const [];
      }
    }
    return [...reasons];
  }
}

/// A kind of customization that a user can set up for an agent.
enum CustomizationKind { skills, plugins, rules, agents, hooks, mcpServers }

/// Who set up a customization, and for whom.
enum CustomizationScope {
  /// The user set it up for themselves, for all their work or for one
  /// workspace.
  user,

  /// It's part of a workspace or its repository, for everyone who works
  /// there.
  workspace,

  /// The user's organization recommends it.
  ///
  /// What an organization requires isn't covered. Agents pick that up
  /// whatever they are configured to inherit.
  organization,
}

/// Where to learn about the environments that an agent's conversations ran
/// in.
///
/// Extend this to support a new agent.
abstract base class EnvironmentSource {
  /// Creates an environment source.
  const EnvironmentSource();

  /// The ID of the conversation running the current process, or `null` if
  /// this source can't detect one.
  String? get currentConversationId => null;

  /// Loads what is known about the environment of [conversationId].
  ///
  /// The parts that can't be learned are [Unknown]. If nothing can be
  /// learned, for example because the agent doesn't know the conversation,
  /// they all are.
  Future<AgentEnvironment> loadEnvironment(String conversationId);
}

/// Which conversation an environment belongs to: when it was created, and
/// how it was started.
final class const ConversationIdentity({
  /// The ID of the conversation that the user started and that this one
  /// descends from, which is this conversation's own ID if the user started
  /// it.
  required final String rootId,

  /// The ID of the conversation that started this one as a subagent, or
  /// `null` if the user started it.
  final String? parentId,

  /// When the conversation was created, if that's reported.
  final DateTime? createdAt,

  /// The type of agent that this conversation was started as, if it's a
  /// subagent and its type is reported.
  ///
  /// Users and plugins can define agents of their own, so any name can be a
  /// type.
  final String? agentType,

  /// The role that this conversation was given when it was started, if it's
  /// a subagent and its role is reported.
  ///
  /// This is a description that the agent that started it wrote, such as
  /// "Test reviewer", not one of a set of roles.
  final String? role,

  /// The model that this conversation was started with, if that's reported.
  ///
  /// It's named the way the agent's runtime names it, which isn't
  /// necessarily how the model is known to users.
  final String? model,
}) {
  /// Whether another conversation started this one.
  bool get isSubagent => parentId != null;
}
