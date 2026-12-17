// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

void main() {
  group('reasonsNothingIsKnown', () {
    const known = Known(<String>[], Evidence.reportedByAgentRuntime);

    /// The reasons for an environment whose parts are unknown for
    /// [identity], [workspacePaths], [tools], and [customizations], or known
    /// where there is no reason.
    List<String> reasons({
      String? identity,
      String? workspacePaths,
      String? tools,
      String? customizations,
    }) => AgentEnvironment(
      conversationId: 'id',
      identity: identity == null
          ? const Known(
              ConversationIdentity(rootId: 'id'),
              Evidence.reportedByAgentRuntime,
            )
          : Unknown(identity),
      workspacePaths: workspacePaths == null ? known : Unknown(workspacePaths),
      tools: tools == null ? known : Unknown(tools),
      inheritsUserCustomizations: customizations == null
          ? const Known({}, Evidence.reportedByAgentRuntime)
          : Unknown(customizations),
    ).reasonsNothingIsKnown;

    test('is the one reason that every part is unknown', () {
      expect(
        reasons(
          identity: 'not found',
          workspacePaths: 'not found',
          tools: 'not found',
          customizations: 'not found',
        ),
        ['not found'],
      );
    });

    test('is each reason once, in the order of the parts', () {
      expect(
        reasons(
          identity: 'no root',
          workspacePaths: 'no list',
          tools: 'no configuration',
          customizations: 'no configuration',
        ),
        ['no root', 'no list', 'no configuration'],
      );
    });

    test('is empty when any part is known', () {
      expect(reasons(), isEmpty);
      expect(
        reasons(
          identity: 'not found',
          tools: 'not found',
          customizations: 'not found',
        ),
        isEmpty,
      );
      expect(
        reasons(
          identity: 'not found',
          workspacePaths: 'not found',
          tools: 'not found',
        ),
        isEmpty,
      );
    });
  });
}
