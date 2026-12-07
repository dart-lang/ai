// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';

import 'loading.dart';
import 'transcript.dart';

/// Runs a command-line tool that reports on a conversation tree, and returns
/// its exit code.
///
/// [args] may contain a conversation ID, `-h` or `--help`, and the options of
/// [parser], which must not define `help`. Without an ID, the current
/// conversation of the first of [sources] that has one is used.
///
/// The tree is loaded from [sources] (which defaults to
/// [defaultTranscriptSources]) and passed to [report] with the parsed [args]
/// and [out], and [report]'s result is returned. If there is no tree to
/// report on, this returns:
///
/// - 0 after writing the usage to [out] for `--help`.
/// - 64 after writing a message and the usage to [err] if [args] are invalid,
///   or a message if there is no conversation ID.
/// - 1 after writing a message to [err] if the tree can't be loaded.
///
/// The usage is [usage] followed by the help for each option. [out] and [err]
/// default to [stdout] and [stderr].
///
/// This returns the exit code rather than setting [exitCode], so that tests
/// can run a tool in their own process.
Future<int> runConversationCommand(
  List<String> args, {
  required String usage,
  ArgParser? parser,
  List<TranscriptSource>? sources,
  StringSink? out,
  StringSink? err,
  required FutureOr<int> Function(
    ConversationTree tree,
    ArgResults options,
    StringSink out,
  )
  report,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  final searched = sources ?? defaultTranscriptSources();
  // This parses [args] itself, rather than taking `ArgResults`, so that parse
  // errors are reported in one place, and so that skill scripts without
  // options of their own don't need to depend on `package:args`.
  final argParser = (parser ?? ArgParser())
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Print this usage information.',
    );
  final fullUsage = '$usage\n\n${argParser.usage}';

  int usageError(String message) {
    errors
      ..writeln(message)
      ..writeln()
      ..writeln(fullUsage);
    return 64;
  }

  final ArgResults options;
  try {
    options = argParser.parse(args);
  } on FormatException catch (e) {
    return usageError(e.message);
  }
  if (options.flag('help')) {
    output.writeln(fullUsage);
    return 0;
  }
  if (options.rest.length > 1) {
    return usageError('Expected at most one conversation ID: ${options.rest}');
  }

  final conversationId = resolveConversationId(
    options.rest.firstOrNull,
    sources: searched,
  );
  if (conversationId == null) {
    errors.writeln(
      'No conversation ID given, and no current conversation detected.',
    );
    return 64;
  }

  final ConversationTree tree;
  try {
    tree = await loadConversationTree(conversationId, sources: searched);
  } on TranscriptNotFoundException catch (e) {
    errors.writeln(e);
    return 1;
  } on FileSystemException catch (e) {
    errors.writeln("Can't read the transcript of $conversationId: $e");
    return 1;
  }
  return report(tree, options, output);
}
