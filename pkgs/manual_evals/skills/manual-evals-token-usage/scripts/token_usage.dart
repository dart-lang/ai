// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Prints a Markdown report of the token usage of a conversation and its
/// subagents.
///
/// ```sh
/// dart run scripts/token_usage.dart [conversation-id]
/// ```
///
/// Without an ID, it reports on the current conversation.
library;

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';

Future<void> main(List<String> args) async => exitCode = await run(args);

/// Runs this script with [args] and returns its exit code.
///
/// Transcripts are found using [environment], and output is written to [out]
/// and [err]. They default to the process's.
Future<int> run(
  List<String> args, {
  Map<String, String>? environment,
  StringSink? out,
  StringSink? err,
}) => runConversationCommand(
  args,
  usage: 'Usage: dart run scripts/token_usage.dart [conversation-id]',
  sources: defaultTranscriptSources(environment: environment),
  out: out,
  err: err,
  report: (tree, _, out) {
    out.write(formatTokenReport(tree));
    return 0;
  },
);
