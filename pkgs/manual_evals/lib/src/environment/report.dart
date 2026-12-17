// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import '../text.dart';
import 'environment.dart';
import 'finding.dart';
import 'sdks.dart';

/// Returns a Markdown report of [environment], the environment that a
/// conversation ran in, and of the Dart and Flutter SDKs [dartSdk] and
/// [flutterSdk].
///
/// The report says what is known about each part, or that the part is
/// unknown, and why. It marks what was observed now rather than reported by
/// the agent's runtime, which is how the SDKs on this machine are found.
///
/// If nothing is known about the conversation, all for the same reason, the
/// report says so once instead of for each part.
String formatEnvironmentReport(
  AgentEnvironment environment, {
  required Finding<DartSdk> dartSdk,
  required Finding<FlutterSdk?> flutterSdk,
}) {
  final lines = [
    '# Environment of conversation ${_code(environment.conversationId)}',
    '',
    _evidenceNote,
    '',
    '## Conversation',
    '',
    if (environment.reasonsNothingIsKnown case [final reason])
      '- Everything about it: ${_unknown(reason)}'
    else ...[
      ..._identityLines(environment.identity),
      _line('Workspaces', environment.workspacePaths, _formatAll),
      '',
      '## Agent',
      '',
      _line(
        'Tools',
        environment.tools,
        (tools) => '${_formatAll(tools)} (${formatNumber(tools.length)})',
      ),
      ..._inheritanceLines(environment.inheritedCustomizations),
    ],
    '',
    '## SDKs',
    '',
    _line('Dart', dartSdk, _formatDartSdk),
    _line('Flutter', flutterSdk, _formatFlutterSdk),
  ];
  return '${lines.join('\n')}\n';
}

/// How a report marks what was learned by [Evidence.observedNow].
const _observedNowMark = 'observed now';

/// The note that says how the parts of a report were learned.
const _evidenceNote =
    "The agent's runtime reported what's here, except for what is marked "
    '"$_observedNowMark": that is how this machine is now, which may not be '
    'how it was when the conversation ran.';

/// What a report says of a detail that the agent's runtime leaves out.
const _notReported = 'not reported';

/// A list item that says what [finding] found about [label]: its value as
/// [describe] formats it, marked with how it was learned, or that it's
/// unknown.
String _line<T>(
  String label,
  Finding<T> finding,
  String Function(T value) describe,
) => switch (finding) {
  Known(:final value, :final evidence) =>
    '- $label: ${describe(value)}${_mark(evidence)}',
  Unknown(:final reason) => '- $label: ${_unknown(reason)}',
};

/// The list items that say which conversation [finding] found.
List<String> _identityLines(Finding<ConversationIdentity> finding) {
  switch (finding) {
    case Unknown(:final reason):
      return ['- Identity: ${_unknown(reason)}'];
    case Known(value: final identity, :final evidence):
      final ConversationIdentity(:rootId, :parentId, :createdAt, :model) =
          identity;
      final mark = _mark(evidence);
      return [
        '- Started by: ${_formatStarter(identity)}$mark',
        if (parentId != null && parentId != rootId)
          '- Root conversation: ${_code(rootId)}$mark',
        '- Created: '
            '${createdAt == null ? _notReported : _formatTime(createdAt)}$mark',
        '- Model: ${model == null ? _notReported : _code(model)}$mark',
      ];
  }
}

/// Who started the conversation with [identity], and as what.
String _formatStarter(ConversationIdentity identity) {
  final ConversationIdentity(:parentId, :agentType, :role) = identity;
  if (parentId == null) return 'the user';
  return [
    'conversation ${_code(parentId)}, as a',
    if (agentType != null) _code(agentType),
    'subagent',
    if (role != null) 'with the role ${_code(oneLine(role))}',
  ].join(' ');
}

/// The list items that say, for each scope, which kinds of customization an
/// agent picks up from it, according to [finding].
List<String> _inheritanceLines(
  Finding<Map<CustomizationKind, Set<CustomizationScope>>> finding,
) {
  switch (finding) {
    case Unknown(:final reason):
      return ['- Inherited customizations: ${_unknown(reason)}'];
    case Known(value: final scopesOfKinds, :final evidence):
      String kindsFrom(CustomizationScope scope) {
        final labels = [
          for (final MapEntry(key: kind, value: scopes)
              in scopesOfKinds.entries)
            if (scopes.contains(scope)) _label(kind),
        ];
        return labels.isEmpty ? 'none' : labels.join(', ');
      }

      final mark = _mark(evidence);
      return [
        for (final scope in CustomizationScope.values)
          '- Inherits ${_possessive(scope)}: ${kindsFrom(scope)}$mark',
      ];
  }
}

/// Whose customizations those of [scope] are, as a report puts it.
String _possessive(CustomizationScope scope) => switch (scope) {
  CustomizationScope.user => "the user's",
  CustomizationScope.workspace => "the workspace's",
  CustomizationScope.organization => "the organization's",
};

/// What a report calls [kind].
String _label(CustomizationKind kind) => switch (kind) {
  CustomizationKind.skills => 'skills',
  CustomizationKind.plugins => 'plugins',
  CustomizationKind.rules => 'rules',
  CustomizationKind.agents => 'agents',
  CustomizationKind.hooks => 'hooks',
  CustomizationKind.mcpServers => 'MCP servers',
};

String _formatDartSdk(DartSdk sdk) =>
    '${_text(sdk.version)} at ${_code(sdk.executable)}';

String _formatFlutterSdk(FlutterSdk? sdk) {
  if (sdk == null) return 'none on the path';
  final FlutterSdk(:version, :channel, :dartVersion, :root) = sdk;
  final details = [
    if (channel != null) '${_text(channel)} channel',
    if (dartVersion != null) 'with Dart ${_text(dartVersion)}',
  ];
  return [
    _text(version),
    if (details.isNotEmpty) '(${details.join(', ')})',
    if (root != null) 'at ${_code(root)}',
  ].join(' ');
}

/// Formats [names], such as paths, as code, or says that there are none.
String _formatAll(List<String> names) =>
    names.isEmpty ? 'none' : names.map(_code).join(', ');

/// Formats [time] to the minute in UTC, for example `2026-12-07 22:41 UTC`.
String _formatTime(DateTime time) {
  final DateTime(:year, :month, :day, :hour, :minute) = time.toUtc();
  String padded(int number, [int width = 2]) => '$number'.padLeft(width, '0');
  return '${padded(year, 4)}-${padded(month)}-${padded(day)} '
      '${padded(hour)}:${padded(minute)} UTC';
}

/// How a report marks what was learned by [evidence].
String _mark(Evidence evidence) => switch (evidence) {
  Evidence.reportedByAgentRuntime => '',
  Evidence.observedNow => ' ($_observedNowMark)',
};

/// What a report says of a part that's unknown for [reason].
///
/// A reason can quote text from outside, such as a tool's error message, so
/// it's shown as written and not read as Markdown.
String _unknown(String reason) => 'unknown (${_text(reason)})';

/// Returns [text] on one line, to be shown as written.
String _text(String text) => escapeMarkdown(oneLine(text));

/// Returns [text] as code, on one line.
String _code(String text) {
  final line = oneLine(text);
  return line.isEmpty ? '(empty)' : codeSpan(line);
}
