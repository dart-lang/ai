// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:manual_evals/manual_evals.dart';
import 'package:manual_evals/src/sources/antigravity/metadata.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The metadata of a conversation that the user started, in the shape the
/// runtime reports it, with made-up values.
const _topLevel = <String, Object?>{
  'createdAt': '2026-11-03T14:49:14.750229469Z',
  'parentConversationId': '',
  'rootConversationId': 'top',
  'workspaceUris': <String>[],
  'subagentSpec': null,
  'staticConfig': null,
  'nestingDepth': 0,
};

/// The metadata of a conversation that `top` started as a subagent.
const _subagent = <String, Object?>{
  'createdAt': '2026-12-07T22:41:31.354499640Z',
  'parentConversationId': 'top',
  'rootConversationId': 'top',
  'workspaceUris': <String>[],
  'subagentSpec': {
    'typeName': 'self',
    'role': 'Reviewer',
    'initialPrompt': 'Review the change.',
    'inherit': true,
    'model': 'MODEL_EXAMPLE',
  },
  'staticConfig': {'agentConfig': <String, Object?>{}},
  'nestingDepth': 1,
};

/// The metadata of a subagent whose agent has the configuration [agentConfig].
Map<String, Object?> _subagentWith(Map<String, Object?> agentConfig) => {
  ..._subagent,
  'staticConfig': {'agentConfig': agentConfig},
};

/// What `agentapi get-conversation-metadata` prints for [metadata].
String _output(Map<String, Object?> metadata) => jsonEncode({
  'response': {
    'conversationMetadata': {'metadata': metadata},
  },
});

/// Reads [metadata] the way it's read from the runtime.
ConversationMetadata _read(Map<String, Object?> metadata) {
  final Known(:value) = ConversationMetadata.parse(
    _output(metadata),
  ) as Known<ConversationMetadata>;
  return value;
}

/// Why a part is unknown for a conversation whose agent's configuration the
/// runtime doesn't report.
const _noAgentConfig = "the runtime didn't report the agent's configuration";

Matcher _isUnknown(Object? reason) =>
    isA<Unknown>().having((unknown) => unknown.reason, 'reason', reason);

void main() {
  group('parse', () {
    test('reads what the runtime reports', () {
      expect(
        ConversationMetadata.parse(_output(_topLevel)),
        isA<Known<ConversationMetadata>>().having(
          (known) => known.evidence,
          'evidence',
          Evidence.reportedByAgentRuntime,
        ),
      );
    });

    test('is unknown when the runtime reports an error', () {
      expect(
        ConversationMetadata.parse(
          jsonEncode({
            'response': <String, Object?>{},
            'error': 'rpc error: code = NotFound\ndesc = not found',
          }),
        ),
        _isUnknown(
          'the runtime reported an error: rpc error: code = NotFound '
          'desc = not found',
        ),
      );
    });

    for (final (description, output, reason) in [
      ('is not JSON', 'connection refused', "isn't JSON"),
      ('is not an object', '[]', 'has no conversation metadata'),
      ('has no metadata', '{"response": {}}', 'has no conversation metadata'),
      (
        'has metadata that is not an object',
        '{"response": {"conversationMetadata": {"metadata": []}}}',
        'has no conversation metadata',
      ),
    ]) {
      test('is unknown when the response $description', () {
        expect(
          ConversationMetadata.parse(output),
          _isUnknown("the runtime's response $reason"),
        );
      });
    }
  });

  group('identity', () {
    ConversationIdentity identity(Map<String, Object?> metadata) {
      final Known(:value, :evidence) =
          _read(metadata).identity as Known<ConversationIdentity>;
      expect(evidence, Evidence.reportedByAgentRuntime);
      return value;
    }

    test('of a conversation that the user started', () {
      final topLevel = identity(_topLevel);

      expect(topLevel.rootId, 'top');
      expect(topLevel.parentId, isNull);
      expect(topLevel.isSubagent, isFalse);
      // The runtime reports nanoseconds.
      expect(
        topLevel.createdAt,
        DateTime.utc(2026, 11, 3, 14, 49, 14, 750, 229),
      );
      expect(topLevel.agentType, isNull);
      expect(topLevel.role, isNull);
      expect(topLevel.model, isNull);
    });

    test('of a subagent', () {
      final subagent = identity(_subagent);

      expect(subagent.rootId, 'top');
      expect(subagent.parentId, 'top');
      expect(subagent.isSubagent, isTrue);
      expect(subagent.createdAt, isNotNull);
      expect(subagent.agentType, 'self');
      expect(subagent.role, 'Reviewer');
      expect(subagent.model, 'MODEL_EXAMPLE');
    });

    test('has no model when the runtime does not specify one', () {
      final subagent = identity({
        ..._subagent,
        'subagentSpec': {'typeName': 'self', 'model': 'MODEL_UNSPECIFIED'},
      });

      expect(subagent.agentType, 'self');
      expect(subagent.model, isNull);
    });

    test('leaves out what the runtime does not report', () {
      final subagent = identity({
        'rootConversationId': 'top',
        'createdAt': 'yesterday',
        'subagentSpec': 'self',
      });

      expect(subagent.rootId, 'top');
      expect(subagent.createdAt, isNull);
      expect(subagent.agentType, isNull);
    });

    test('is unknown when the metadata has no root conversation', () {
      for (final metadata in [
        {..._topLevel}..remove('rootConversationId'),
        {..._topLevel, 'rootConversationId': ''},
        {..._topLevel, 'rootConversationId': 7},
      ]) {
        expect(
          _read(metadata).identity,
          _isUnknown('the metadata has no `rootConversationId`'),
        );
      }
    });
  });

  group('workspacePaths', () {
    test('are the paths of the workspace URIs', () {
      final repo = p.absolute('my repo');
      final other = p.absolute('other');

      final Known(value: paths, :evidence) =
          _read({
                ..._topLevel,
                'workspaceUris': ['${Uri.file(repo)}', '${Uri.file(other)}'],
              }).workspacePaths
              as Known<List<String>>;

      expect(paths, [repo, other]);
      expect(evidence, Evidence.reportedByAgentRuntime);
    });

    test('keep a URI that is not for a local file', () {
      const uris = [
        'vscode-remote://ssh-remote+host/home/me/repo',
        'file://host/share/repo',
        'file:///home/me/repo?query',
        'not a uri %%',
      ];

      expect(
        _read({..._topLevel, 'workspaceUris': uris}).workspacePaths,
        isA<Known<List<String>>>().having(
          (known) => known.value,
          'value',
          uris,
        ),
      );
    });

    test('are known to be empty for a conversation without workspaces', () {
      expect(
        _read(_topLevel).workspacePaths,
        isA<Known<List<String>>>().having(
          (known) => known.value,
          'value',
          isEmpty,
        ),
      );
    });

    test('are unknown when the metadata does not list them', () {
      for (final metadata in [
        {..._topLevel}..remove('workspaceUris'),
        {..._topLevel, 'workspaceUris': 'file:///home/me/repo'},
        {
          ..._topLevel,
          'workspaceUris': [
            'file:///home/me/repo',
            {'uri': 'file:///home/me/other'},
          ],
        },
      ]) {
        expect(
          _read(metadata).workspacePaths,
          _isUnknown('the metadata has no list of `workspaceUris`'),
        );
      }
    });
  });

  group('tools', () {
    test('are the names of the tools the agent was given, in order', () {
      final Known(value: tools, :evidence) =
          _read(
                _subagentWith({
                  'mixinConfig': {
                    'tools': [
                      {'name': 'read_file', 'builtin': true},
                      {'name': 'run_command', 'builtin': true},
                      {'name': 'custom', 'builtin': false},
                    ],
                    'promptSections': <Object?>[],
                  },
                }),
              ).tools
              as Known<List<String>>;

      expect(tools, ['read_file', 'run_command', 'custom']);
      expect(evidence, Evidence.reportedByAgentRuntime);
    });

    test('are unknown for a conversation that the user started', () {
      expect(_read(_topLevel).tools, _isUnknown(_noAgentConfig));
    });

    test('are unknown when the configuration does not list them', () {
      for (final agentConfig in <Map<String, Object?>>[
        {},
        {'mixinConfig': <String, Object?>{}},
        {
          'mixinConfig': {'tools': <Object?>[]},
        },
        {
          'mixinConfig': {
            'tools': [
              {'name': 'read_file'},
              {'builtin': true},
            ],
          },
        },
        {
          'mixinConfig': {
            'tools': ['read_file'],
          },
        },
      ]) {
        expect(
          _read(_subagentWith(agentConfig)).tools,
          _isUnknown("the agent's configuration doesn't list its tools"),
        );
      }
    });
  });

  group('inheritedCustomizations', () {
    const prefix = 'CUSTOMIZATION_INHERITANCE_MODE_';
    const user = CustomizationScope.user;
    const workspace = CustomizationScope.workspace;
    const organization = CustomizationScope.organization;
    const everyScope = {user, workspace, organization};

    /// The scopes that an agent with the customization [discovery]
    /// configuration picks each kind up from.
    Map<CustomizationKind, Set<CustomizationScope>> inherited(
      Map<String, Object?> discovery,
    ) {
      final Known(:value, :evidence) =
          _read(_subagentWith({'customizationDiscovery': discovery}))
                  .inheritedCustomizations
              as Known<Map<CustomizationKind, Set<CustomizationScope>>>;
      expect(evidence, Evidence.reportedByAgentRuntime);
      expect(value.keys, CustomizationKind.values);
      return value;
    }

    test('is every scope, or none, for a kind that says', () {
      expect(
        inherited({
          'skills': {'inheritUser': true, 'skillsPaths': <Object?>[]},
          'agents': {'inheritUser': true},
          'mcp': {'inheritUser': false, 'servers': <Object?>[]},
          'plugins': {'inheritUser': true},
          'rules': {'inheritUser': false},
          'hooks': {'inheritUser': true},
          'kindEnablement': <String, Object?>{},
          'inheritanceMode': '${prefix}UNSPECIFIED',
        }),
        {
          CustomizationKind.skills: everyScope,
          CustomizationKind.plugins: everyScope,
          CustomizationKind.rules: isEmpty,
          CustomizationKind.agents: everyScope,
          CustomizationKind.hooks: everyScope,
          CustomizationKind.mcpServers: isEmpty,
        },
      );
    });

    test('is every scope when the kinds do not say and no mode is chosen', () {
      for (final discovery in <Map<String, Object?>>[
        {},
        {
          'skills': {'skillsPaths': <Object?>[]},
          'mcp': null,
          'rules': null,
          'kindEnablement': {'skill': true, 'mcp': true},
          'inheritanceMode': '${prefix}UNSPECIFIED',
        },
      ]) {
        expect(inherited(discovery).values, everyElement(everyScope));
      }
    });

    for (final (mode, scopes) in [
      ('ALL', everyScope),
      ('NONE', <CustomizationScope>{}),
      ('REPO_AND_ORG', {workspace, organization}),
      ('ORG_ONLY', {organization}),
    ]) {
      test('follows the mode $mode for a kind that does not say', () {
        // A kind that says isn't affected by the mode.
        final says = scopes.isEmpty;
        final inheritance = inherited({
          'skills': {'inheritUser': says},
          'inheritanceMode': '$prefix$mode',
        });

        expect(
          inheritance.remove(CustomizationKind.skills),
          says ? everyScope : isEmpty,
        );
        expect(inheritance.values, everyElement(scopes));
      });
    }

    test('is no scope for a kind that is disabled', () {
      final inheritance = inherited({
        'skills': {'inheritUser': true},
        'kindEnablement': {'skill': false, 'mcp': false, 'plugin': true},
      });

      expect(inheritance[CustomizationKind.skills], isEmpty);
      expect(inheritance[CustomizationKind.mcpServers], isEmpty);
      expect(inheritance[CustomizationKind.plugins], everyScope);
      expect(inheritance[CustomizationKind.rules], everyScope);
    });

    test('knows the name the runtime uses to disable each kind', () {
      // The names are singular, except for hooks.
      final inheritance = inherited({
        'kindEnablement': {
          'skill': false,
          'plugin': false,
          'rule': false,
          'agent': false,
          'hooks': false,
          'mcp': false,
        },
      });

      expect(inheritance.values, everyElement(isEmpty));
    });

    test('is unknown for a conversation that the user started', () {
      expect(
        _read(_topLevel).inheritedCustomizations,
        _isUnknown(_noAgentConfig),
      );
    });

    test('is unknown when the configuration is not understood', () {
      expect(
        _read(_subagentWith({})).inheritedCustomizations,
        _isUnknown("the agent's configuration has no `customizationDiscovery`"),
      );
      expect(
        _read(
          _subagentWith({
            'customizationDiscovery': {'inheritanceMode': '${prefix}SOME'},
          }),
        ).inheritedCustomizations,
        _isUnknown("the inheritance mode `${prefix}SOME` isn't known"),
      );
    });
  });
}
