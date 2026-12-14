// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Prints a Markdown report of the environment that a conversation ran in.
///
/// ```sh
/// dart run scripts/inspect_environment.dart [conversation-id]
/// ```
library;

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';

Future<void> main(List<String> args) async => exitCode = await run(args);

/// Runs this script with [args] and returns its exit code.
///
/// The current conversation is detected from [environment], and the agent's
/// runtime and `flutter` are run with [runProcess]. Output is written to
/// [out] and [err]. They default to the process's, and to starting a process.
Future<int> run(
  List<String> args, {
  Map<String, String>? environment,
  ProcessRunner? runProcess,
  StringSink? out,
  StringSink? err,
}) => runEnvironmentCommand(
  args,
  usage: 'Usage: dart run scripts/inspect_environment.dart [conversation-id]',
  source: AntigravityEnvironmentSource(
    environment: environment,
    runProcess: runProcess,
  ),
  out: out,
  err: err,
  report: (agentEnvironment, _, out) async {
    out.write(
      formatEnvironmentReport(
        agentEnvironment,
        dartSdk: currentDartSdk(),
        flutterSdk: await detectFlutterSdk(runProcess: runProcess),
      ),
    );
    return 0;
  },
);
