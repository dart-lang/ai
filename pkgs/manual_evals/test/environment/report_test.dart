// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

const _runtime = Evidence.reportedByAgentRuntime;
const _now = Evidence.observedNow;

const _dartSdk = Known(
  DartSdk(version: '3.13.4', executable: '/sdks/dart/bin/dart'),
  _now,
);

const _noFlutterSdk = Known<FlutterSdk?>(null, _now);

const _everyScope = {...CustomizationScope.values};

/// The identity of a conversation that the user started.
const _userStarted = Known(ConversationIdentity(rootId: 'top'), _runtime);

/// The environment of the conversation `sub`, with [identity] and with the
/// other parts as given, or else with a typical value.
AgentEnvironment _environment({
  Finding<ConversationIdentity> identity = _userStarted,
  Finding<List<String>> workspacePaths = const Known(['/work/repo'], _runtime),
  Finding<List<String>> tools = const Known(['read_file'], _runtime),
  Finding<Map<CustomizationKind, Set<CustomizationScope>>>?
  inheritedCustomizations,
}) => AgentEnvironment(
  conversationId: 'sub',
  identity: identity,
  workspacePaths: workspacePaths,
  tools: tools,
  inheritedCustomizations:
      inheritedCustomizations ??
      Known({
        for (final kind in CustomizationKind.values) kind: _everyScope,
      }, _runtime),
);

/// The report on [environment] on a machine with a Dart SDK and [flutterSdk].
String _report(
  AgentEnvironment environment, {
  Finding<FlutterSdk?> flutterSdk = _noFlutterSdk,
}) => formatEnvironmentReport(
  environment,
  dartSdk: _dartSdk,
  flutterSdk: flutterSdk,
);

/// The line of [report] that starts with [label].
String _line(String report, String label) => report
    .split('\n')
    .singleWhere(
      (line) => line.startsWith('- $label: '),
      orElse: () => fail('No one "$label" line in:\n$report'),
    );

void main() {
  test('reports the conversation, its agent, and the SDKs', () {
    final report = _report(
      _environment(
        identity: Known(
          ConversationIdentity(
            rootId: 'top',
            parentId: 'top',
            createdAt: DateTime.utc(2026, 12, 7, 22, 41, 31),
            agentType: 'self',
            role: 'Test\nreviewer',
            model: 'MODEL_EXAMPLE',
          ),
          _runtime,
        ),
        workspacePaths: const Known(['/work/repo', '/work/other'], _runtime),
        tools: const Known(['read_file', 'run_command', 'custom'], _runtime),
        inheritedCustomizations: Known({
          for (final kind in CustomizationKind.values) kind: _everyScope,
          CustomizationKind.skills: const {
            CustomizationScope.workspace,
            CustomizationScope.organization,
          },
          CustomizationKind.mcpServers: const {},
        }, _runtime),
      ),
      flutterSdk: const Known(
        FlutterSdk(
          version: '3.41.0',
          channel: 'stable',
          revision: 'abc123',
          dartVersion: '3.13.4',
          root: '/sdks/flutter',
        ),
        _now,
      ),
    );

    expect(report, '''
# Environment of conversation `sub`

The agent's runtime reported what's here, except for what is marked "observed now": that is how this machine is now, which may not be how it was when the conversation ran.

## Conversation

- Started by: conversation `top`, as a `self` subagent with the role `Test reviewer`
- Created: 2026-12-07 22:41 UTC
- Model: `MODEL_EXAMPLE`
- Workspaces: `/work/repo`, `/work/other`

## Agent

- Tools: `read_file`, `run_command`, `custom` (3)
- Inherits the user's: plugins, rules, agents, hooks
- Inherits the workspace's: skills, plugins, rules, agents, hooks
- Inherits the organization's: skills, plugins, rules, agents, hooks

## SDKs

- Dart: 3.13.4 at `/sdks/dart/bin/dart` (observed now)
- Flutter: 3.41.0 (stable channel, with Dart 3.13.4) at `/sdks/flutter` (observed now)
''');
  });

  test('reports a conversation that the user started', () {
    const reason = "the runtime didn't report the agent's configuration";
    final report = _report(
      _environment(
        workspacePaths: const Known([], _runtime),
        tools: const Unknown(reason),
        inheritedCustomizations: const Unknown(reason),
      ),
    );

    expect(_line(report, 'Started by'), endsWith(': the user'));
    expect(report, isNot(contains('Root conversation')));
    expect(_line(report, 'Created'), endsWith(': not reported'));
    expect(_line(report, 'Model'), endsWith(': not reported'));
    expect(_line(report, 'Workspaces'), endsWith(': none'));
    expect(_line(report, 'Tools'), endsWith(': unknown ($reason)'));
    expect(
      _line(report, 'Inherited customizations'),
      endsWith(': unknown ($reason)'),
    );
  });

  test('reports the root of a subagent that a subagent started', () {
    final report = _report(
      _environment(
        identity: const Known(
          ConversationIdentity(rootId: 'top', parentId: 'middle'),
          _runtime,
        ),
      ),
    );

    expect(
      _line(report, 'Started by'),
      endsWith(': conversation `middle`, as a subagent'),
    );
    expect(_line(report, 'Root conversation'), endsWith(': `top`'));
  });

  test('says which kinds are inherited from each scope, or none', () {
    for (final (scopes, kinds) in [
      (_everyScope, 'skills, plugins, rules, agents, hooks, MCP servers'),
      (const <CustomizationScope>{}, 'none'),
    ]) {
      final report = _report(
        _environment(
          inheritedCustomizations: Known({
            for (final kind in CustomizationKind.values) kind: scopes,
          }, _runtime),
        ),
      );

      for (final whose in ['user', 'workspace', 'organization']) {
        expect(_line(report, "Inherits the $whose's"), endsWith(': $kinds'));
      }
    }
  });

  test('says of each unknown part why it is unknown', () {
    final report = _report(
      _environment(
        identity: const Unknown('the metadata has no `rootConversationId`'),
        workspacePaths: const Unknown('no <list> of *URIs*'),
      ),
      flutterSdk: const Unknown('`flutter --version` exited with code 1'),
    );

    // A reason is shown as written, not read as Markdown.
    expect(
      _line(report, 'Identity'),
      endsWith(r': unknown (the metadata has no \`rootConversationId\`)'),
    );
    expect(
      _line(report, 'Workspaces'),
      endsWith(r': unknown (no \<list> of \*URIs\*)'),
    );
    expect(
      _line(report, 'Flutter'),
      endsWith(r': unknown (\`flutter --version\` exited with code 1)'),
    );
    expect(report, isNot(contains('Started by')));
    // What is known is still reported.
    expect(_line(report, 'Tools'), endsWith(': `read_file` (1)'));
  });

  test('says once that nothing is known about the conversation', () {
    const unknown = Unknown('the runtime reported an error: not found');
    final report = _report(
      _environment(
        identity: unknown,
        workspacePaths: unknown,
        tools: unknown,
        inheritedCustomizations: unknown,
      ),
    );

    expect(report, '''
# Environment of conversation `sub`

The agent's runtime reported what's here, except for what is marked "observed now": that is how this machine is now, which may not be how it was when the conversation ran.

## Conversation

- Everything about it: unknown (the runtime reported an error: not found)

## SDKs

- Dart: 3.13.4 at `/sdks/dart/bin/dart` (observed now)
- Flutter: none on the path (observed now)
''');
  });

  test('reports each unknown part when their reasons differ', () {
    final report = _report(
      _environment(
        identity: const Unknown('one reason'),
        workspacePaths: const Unknown('another reason'),
        tools: const Unknown('one reason'),
        inheritedCustomizations: const Unknown('one reason'),
      ),
    );

    expect(_line(report, 'Identity'), endsWith(': unknown (one reason)'));
    expect(_line(report, 'Workspaces'), endsWith(': unknown (another reason)'));
    expect(report, isNot(contains('Everything about it')));
  });

  test('marks whatever was observed now', () {
    final report = _report(
      _environment(
        identity: const Known(ConversationIdentity(rootId: 'top'), _now),
        workspacePaths: const Known(['/work/repo'], _now),
      ),
    );

    for (final label in ['Started by', 'Created', 'Model', 'Workspaces']) {
      expect(_line(report, label), endsWith(' (observed now)'));
    }
    expect(_line(report, 'Tools'), isNot(contains('observed now')));
  });

  test('reports a Flutter SDK that only reports its version', () {
    final report = _report(
      _environment(),
      flutterSdk: const Known(FlutterSdk(version: '0.0.0-unknown'), _now),
    );

    expect(_line(report, 'Flutter'), '- Flutter: 0.0.0-unknown (observed now)');
  });

  test('shows the details of an SDK as written', () {
    final report = _report(
      _environment(),
      flutterSdk: const Known(
        FlutterSdk(version: '3.41.0', channel: '[user-branch]'),
        _now,
      ),
    );

    expect(_line(report, 'Flutter'), contains(r'(\[user-branch\] channel)'));
  });
}
