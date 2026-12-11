// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/src/process.dart';
import 'package:test/test.dart';

void main() {
  test('firstLine is the first line that is not blank', () {
    expect(firstLine('\n  \nfirst\nsecond\n'), 'first');
    expect(firstLine('only'), 'only');
  });

  test('firstLine is null when there is no output', () {
    expect(firstLine(''), isNull);
    expect(firstLine(' \n\n'), isNull);
    expect(firstLine(null), isNull);
  });
}
