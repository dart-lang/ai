// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Builders for the output of `dart analyze --format=json`, for tests.
library;

import 'dart:convert';

/// The analyzer's output when it reports [diagnostics] (see [diagnostic]).
String analyzerOutput(List<Object?> diagnostics) =>
    jsonEncode({'version': 1, 'diagnostics': diagnostics});

/// A diagnostic in [file], the way the analyzer reports it.
Map<String, Object?> diagnostic({
  required String file,
  String code = 'unused_local_variable',
  String severity = 'WARNING',
  int line = 1,
  int column = 1,
  String message = 'A problem.',
  String? documentation,
}) => {
  'code': code,
  'severity': severity,
  'type': 'STATIC_WARNING',
  'location': {
    'file': file,
    'range': {
      'start': {'offset': 0, 'line': line, 'column': column},
      'end': {'offset': 1, 'line': line, 'column': column + 1},
    },
  },
  'problemMessage': message,
  'correctionMessage': 'Try fixing it.',
  'documentation': ?documentation,
};
