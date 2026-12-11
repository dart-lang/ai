// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

/// Runs [executable] with [arguments] and returns its result, the way
/// `Process.run` does.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// The [ProcessRunner] used when none is given.
///
/// It runs a process, reading its output as UTF-8, which is what the Dart
/// and Flutter tools write even where it isn't the system encoding, as on
/// Windows.
///
/// With [runInShell], the system's shell finds and runs [executable]. Windows
/// needs that for a batch file, such as `flutter.bat`.
Future<ProcessResult> defaultProcessRunner(
  String executable,
  List<String> arguments, {
  bool runInShell = false,
}) => Process.run(
  executable,
  arguments,
  runInShell: runInShell,
  stdoutEncoding: _utf8,
  stderrEncoding: _utf8,
);

const _utf8 = Utf8Codec(allowMalformed: true);

/// The first line of [output] that isn't blank, or `null` if there is none.
String? firstLine(Object? output) => output == null
    ? null
    : LineSplitter.split('$output')
          .where((line) => line.trim().isNotEmpty)
          .firstOrNull;
