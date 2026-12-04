// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Runs this package's scripts in the test's process.
library;

import 'package:manual_evals/manual_evals.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

/// A script's `run` function.
typedef Script = Future<int> Function(
  List<String> args, {
  Map<String, String>? environment,
  StringSink? out,
  StringSink? err,
});

/// The exit code and output of a script.
typedef ScriptResult = ({int exitCode, String stdout, String stderr});

/// Runs [script] with [args], reading transcripts from the test sandbox.
///
/// The script sees only [environment] and the variable that points it at the
/// sandbox, not the environment of the test's process.
Future<ScriptResult> runScript(
  Script script,
  List<String> args, {
  Map<String, String> environment = const {},
}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final exitCode = await script(
    args,
    environment: {
      AntigravityTranscriptSource.rootsEnvironmentVariable: d.sandbox,
      ...environment,
    },
    out: out,
    err: err,
  );
  return (exitCode: exitCode, stdout: '$out', stderr: '$err');
}
