// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Prints a Markdown report that grades the Dart code in a directory.
///
/// ```sh
/// dart run scripts/code_quality.dart <directory>
/// ```
library;

import 'dart:io';

import 'package:manual_evals/manual_evals.dart';

Future<void> main(List<String> args) async => exitCode = await run(args);

/// Runs this script with [args] and returns its exit code.
///
/// The Dart analyzer is run with [runProcess], which defaults to starting a
/// process. Output is written to [out] and [err], which default to the
/// process's.
Future<int> run(
  List<String> args, {
  ProcessRunner? runProcess,
  StringSink? out,
  StringSink? err,
}) => runCodeAnalysisCommand(
  args,
  usage: 'Usage: dart run scripts/code_quality.dart <directory>',
  runProcess: runProcess,
  out: out,
  err: err,
  report: (analysis, _, out) {
    out.write(formatCodeQualityReport(analysis));
    return 0;
  },
);
