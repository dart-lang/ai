// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:io/io.dart';
import 'package:skills/src/core/cli_dialog_support.dart';
import 'package:skills/src/core/dialog_support.dart';
import 'package:test/test.dart';

void main() {
  group('CliUtilDialogSupport', () {
    // Without a terminal attached, the dialogs return null after validating
    // their options, which is enough to check that the options are accepted.
    test('accepts non-ASCII labels and descriptions', () async {
      final dialogSupport = CliUtilDialogSupport(
        SharedStdIn(const Stream.empty()),
      );
      expect(
        await dialogSupport.showEnhancedMultiSelectDialog([
          const SelectOption(
            'café',
            description: 'Uses “quotes” — and\ttabs… 🎉',
          ),
        ]),
        isNull,
      );
      expect(
        await dialogSupport.showEnhancedSingleSelectDialog([
          const SelectOption('naïve', description: 'résumé'),
        ]),
        isNull,
      );
    });
  });
}
