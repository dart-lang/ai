// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dart_mcp/server.dart';
import 'package:json_rpc_2/error_code.dart' as error_code;
import 'package:json_rpc_2/json_rpc_2.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

void main() {
  test('client can list and get prompts from the server', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithPrompts.new,
    );
    final initializeResult = await environment.initializeServer();

    expect(
      initializeResult.capabilities,
      ServerCapabilities(prompts: Prompts(listChanged: true)),
    );

    final serverConnection = environment.serverConnection;

    final promptsResult = await serverConnection.listPrompts();
    expect(promptsResult.prompts, [TestMCPServerWithPrompts.greeting]);

    final greetingResult = await serverConnection.getPrompt(
      GetPromptRequest(
        name: promptsResult.prompts.single.name,
        arguments: {'style': 'joyously'},
      ),
    );

    expect(
      greetingResult.messages.single,
      PromptMessage(
        role: Role.user,
        content: TextContent(text: 'Please greet me joyously'),
      ),
    );
  });

  test('getting an unknown prompt reports invalid params', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithPrompts.new,
    );
    await environment.initializeServer();

    await expectLater(
      environment.serverConnection.getPrompt(GetPromptRequest(name: 'nope')),
      throwsA(
        isA<RpcException>()
            .having((e) => e.code, 'code', error_code.INVALID_PARAMS)
            .having((e) => e.message, 'message', 'Prompt not found')
            .having((e) => (e.data as Map)['name'], 'data.name', 'nope'),
      ),
    );
  });

  test(
    'getting a prompt without a required argument reports invalid params',
    () async {
      final environment = TestEnvironment(
        TestMCPClient(),
        TestMCPServerWithPrompts.new,
      );
      await environment.initializeServer();

      for (final arguments in [
        null,
        <String, Object?>{},
        {'other': 'x'},
      ]) {
        await expectLater(
          environment.serverConnection.getPrompt(
            GetPromptRequest(name: 'greet me', arguments: arguments),
          ),
          throwsA(
            isA<RpcException>()
                .having((e) => e.code, 'code', error_code.INVALID_PARAMS)
                .having(
                  (e) => e.message,
                  'message',
                  'Missing required prompt arguments',
                )
                .having((e) => (e.data as Map)['name'], 'data.name', 'greet me')
                .having((e) => (e.data as Map)['arguments'], 'data.arguments', [
                  'style',
                ]),
          ),
          reason: 'arguments: $arguments',
        );
      }

      await environment.shutdown();
    },
  );

  test('optional prompt arguments can be left out', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithPrompts.new,
    );
    await environment.initializeServer();

    environment.server.addPrompt(
      Prompt(
        name: 'optional',
        arguments: [PromptArgument(name: 'style', required: false)],
      ),
      (_) => GetPromptResult(messages: []),
    );

    final result = await environment.serverConnection.getPrompt(
      GetPromptRequest(name: 'optional'),
    );
    expect(result.messages, isEmpty);

    await environment.shutdown();
  });

  test('client is notified of changes to prompts from the server', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithPrompts.new,
    );
    await environment.initializeServer();

    final serverConnection = environment.serverConnection;
    expect(
      serverConnection.promptListChanged,
      emitsInOrder([
        PromptListChangedNotification(),
        PromptListChangedNotification(),
        null,
      ]),
      reason: 'We should get a notification for new and removed prompts',
    );

    final server = environment.server;
    server.addPrompt(
      Prompt(name: 'new prompt'),
      (_) => GetPromptResult(messages: []),
    );
    server.removePrompt('new prompt');
    server.sendNotification(PromptListChangedNotification.methodName);
    // Give the notifications a chance to propagate.
    await pumpEventQueue();

    // We need to manually shut down so that the queue of prompt changes doesn't
    // keep the test active.
    await environment.shutdown();
  });
  test('a prompt handler can answer with an input-required result', () async {
    final environment = TestEnvironment(
      TestMCPClient(),
      TestMCPServerWithPrompts.new,
    );
    await environment.initializeServer();

    final server = environment.server;
    server.addPrompt(
      Prompt(name: 'needs input'),
      (_) => InputRequiredResult(requestState: 'waiting'),
    );

    final result = await server.getPrompt(
      GetPromptRequest(name: 'needs input'),
    );
    expect(result.isInputRequired, true);
    expect((result as InputRequiredResult).requestState, 'waiting');

    await environment.shutdown();
  });
}

final class TestMCPServerWithPrompts extends TestMCPServer with PromptsSupport {
  TestMCPServerWithPrompts(super.channel);

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    addPrompt(greeting, _greetingPrompt);
    return super.initialize(initialization);
  }

  FutureOr<GetPromptResult> _greetingPrompt(GetPromptRequest request) {
    return GetPromptResult(
      messages: [
        PromptMessage(
          role: Role.user,
          content: TextContent(
            text: 'Please greet me ${request.arguments!['style']}',
          ),
        ),
      ],
    );
  }

  static final greeting = Prompt(
    name: 'greet me',
    description: 'A prompt for the AI to give a greeting of a particular style',
    arguments: [
      PromptArgument(
        name: 'style',
        description:
            'The style in which the greeting should be (for example, '
            '"joyously" or "angrily")',
        required: true,
      ),
    ],
  );
}
