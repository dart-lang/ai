// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:skills/src/core/terminal_text.dart';
import 'package:test/test.dart';

void main() {
  group('stripTerminalControls', () {
    test('returns null for null, empty, or invisible text', () {
      expect(stripTerminalControls(null), isNull);
      expect(stripTerminalControls(''), isNull);
      expect(stripTerminalControls(' \t\x1b[2J\x07 '), isNull);
    });

    test('leaves plain text, newlines, and Unicode alone', () {
      expect(
        stripTerminalControls('Café — “ok”\nline 2'),
        'Café — “ok”\nline 2',
      );
    });

    test('removes CSI sequences, including SGR', () {
      expect(stripTerminalControls('a\x1b[2Jb\x1b[1;31mc\x1b[0m'), 'abc');
    });

    test('removes OSC sequences terminated by BEL or ST', () {
      expect(
        stripTerminalControls('\x1b]8;;http://x\x1b\\link\x1b]8;;\x07!'),
        'link!',
      );
      expect(stripTerminalControls('a\x1b]52;c;ZXZpbA==\x07b'), 'ab');
    });

    test('removes DCS strings, two-byte escapes, and C1 forms', () {
      expect(stripTerminalControls('a\x1bPq#0\x1b\\b'), 'ab');
      expect(stripTerminalControls('a\x1bcb\x1b7c'), 'abc');
      expect(stripTerminalControls('a\x9b2Jb\x9d0;t\x9cc'), 'abc');
    });

    test('normalizes line breaks and tabs, and drops other controls', () {
      expect(stripTerminalControls('a\r\nb\rc\td\x07\x00e'), 'a\nb\nc de');
    });
  });

  group('toPrintableAscii', () {
    test('leaves printable ASCII and SGR sequences alone', () {
      expect(
        toPrintableAscii('plain \x1b[1mbold\x1b[22m \x1b[0m'),
        'plain \x1b[1mbold\x1b[22m \x1b[0m',
      );
    });

    test('replaces common punctuation with ASCII equivalents', () {
      expect(
        toPrintableAscii('“a” ‘b’ c–d e—f g… •\u00a0h'),
        '"a" \'b\' c-d e--f g... * h',
      );
    });

    test('replaces other non-ASCII characters with ?', () {
      expect(toPrintableAscii('café 🎉'), 'caf? ?');
    });

    test('handles newlines, tabs, and other control characters', () {
      expect(toPrintableAscii('a\r\nb\nc\td\x07\x1b[2Je'), 'a b c d[2Je');
      expect(toPrintableAscii('a\r\nb\rc', keepNewlines: true), 'a\nb\nc');
    });
  });
}
