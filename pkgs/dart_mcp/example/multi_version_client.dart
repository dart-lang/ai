// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A client answering the elicitation that the `greet` tool of
/// `example/multi_version_server.dart` needs.
///
/// Run `dart run example/multi_version_client.dart` to spawn the server over
/// stdio on 2026-07-28, where [InputRequiredResult] is answered and retried
/// automatically. Pass `--legacy` to negotiate 2025-11-25, where it arrives as
/// an `elicitation/create` request.
library;

import 'dart:async';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';

void main(List<String> args) async {
  final client = GreetingClient(
    Implementation(name: 'example dart client', version: '0.1.0'),
  );

  // The server serves stdio when it gets no arguments.
  final process = await Process.start('dart', [
    'run',
    'example/multi_version_server.dart',
  ]);
  final server = client.connectServer(
    stdioChannel(input: process.stdout, output: process.stdin),
  );
  // When the server connection is closed, kill the process.
  unawaited(server.done.then((_) => process.kill()));

  // On 2026-07-28, `callTool` handles `InputRequiredResult` and retries
  // automatically; earlier revisions use `elicitation/create` instead.
  final proposedVersion =
      args.contains('--legacy')
          ? ProtocolVersion.lastLegacyVersion
          : ProtocolVersion.v2026_07_28;
  final initializeResult = await server.initializeAcrossVersions(
    MCPServerInitialization(
      protocolVersion: proposedVersion,
      clientCapabilities: client.capabilities,
      clientInfo: client.implementation,
    ),
  );
  print('initialized on ${initializeResult.protocolVersion.versionString}');

  // The same subscription works on every revision, without passing `_meta`.
  final subscription = server.listen(
    SubscriptionFilter(toolsListChanged: true),
  );
  // Closing the subscription ends this listener too.
  subscription.notifications.listen((notification) async {
    if (notification.method == ToolListChangedNotification.methodName) {
      final tools = await server.listTools();
      print('tools: ${tools.tools.map((tool) => tool.name).join(', ')}');
    }
  });
  final accepted = await subscription.acknowledged;
  if (accepted.toolsListChanged != true) {
    print('tool list changes not accepted');
  }

  // The tool takes no arguments. It asks for the name it greets instead.
  final result = await server.callTool(CallToolRequest(name: 'greet'));
  // `content` belongs to the complete result, so check the type the response
  // carries before reading it. The union erases to a map, so `is` cannot tell
  // the two apart.
  if (result.isInputRequired) {
    throw StateError('The server asked for input this client cannot answer.');
  }
  for (final content in result.content) {
    if (content.isText) print((content as TextContent).text);
  }

  await subscription.close();
  await client.shutdown();
}

/// A client which accepts every form elicitation with the same name.
final class GreetingClient extends MCPClient with ElicitationFormSupport {
  GreetingClient(super.implementation);

  @override
  FutureOr<ElicitResult> handleElicitation(
    ElicitRequest request,
    ServerConnection connection,
  ) {
    print('server asks: ${request.message}');
    return ElicitResult(
      action: ElicitationAction.accept,
      content: {'name': 'world'},
    );
  }
}
