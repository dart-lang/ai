// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// A builder for diagnostics, for tests.
library;

import 'package:manual_evals/manual_evals.dart';

/// A diagnostic with [severity].
Diagnostic problem(
  DiagnosticSeverity severity, {
  String code = 'some_code',
  String path = 'a.dart',
  int line = 1,
  int column = 1,
  String message = 'A problem.',
  String? documentation,
}) => Diagnostic(
  severity: severity,
  code: code,
  path: path,
  line: line,
  column: column,
  message: message,
  documentation: documentation == null ? null : Uri.parse(documentation),
);
