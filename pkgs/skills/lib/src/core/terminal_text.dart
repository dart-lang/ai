// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Matches terminal escape sequences: CSI (e.g. `\x1b[2J`), OSC (e.g.
/// hyperlinks, terminated by BEL or ST), DCS/SOS/PM/APC strings, other
/// two-byte ESC sequences, and their 8-bit C1 forms.
final _escapeSequence = RegExp(
  r'\x1b\[[0-?]*[ -/]*[@-~]'
  r'|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)?'
  r'|\x1b[PX^_][^\x1b]*(?:\x1b\\)?'
  r'|\x1b[ -/]*[0-~]'
  r'|\x9b[0-?]*[ -/]*[@-~]'
  r'|\x9d[^\x07\x9c]*(?:\x07|\x9c)?'
  r'|[\x90\x98\x9e\x9f][^\x9c]*\x9c?',
);

/// Matches control characters other than `\n`.
final _controlCharacter = RegExp(r'[\x00-\x09\x0b-\x1f\x7f-\x9f]');

/// Removes terminal escape sequences and control characters from untrusted
/// [text], so printing it can't restyle, move, or otherwise take over the
/// terminal.
///
/// Line breaks are normalized to `\n` and tabs become spaces. Returns `null`
/// if [text] is `null` or nothing visible is left.
String? stripTerminalControls(String? text) {
  if (text == null) return null;
  final stripped = text
      .replaceAll(_escapeSequence, '')
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .replaceAll('\t', ' ')
      .replaceAll(_controlCharacter, '')
      .trim();
  return stripped.isEmpty ? null : stripped;
}

/// Matches ANSI SGR styling sequences, such as `\x1b[1m` (bold).
final _sgrSequence = RegExp(r'\x1b\[[0-9;]*m');

/// ASCII stand-ins for common non-ASCII punctuation.
const _asciiReplacements = {
  0x00a0: ' ', // No-break space.
  0x2013: '-', // En dash.
  0x2014: '--', // Em dash.
  0x2018: "'", // Left single quote.
  0x2019: "'", // Right single quote.
  0x201c: '"', // Left double quote.
  0x201d: '"', // Right double quote.
  0x2022: '*', // Bullet.
  0x2026: '...', // Ellipsis.
};

/// Converts [text] to printable ASCII, keeping ANSI SGR styling sequences.
///
/// Common punctuation such as curly quotes and dashes is replaced with ASCII
/// equivalents, and any other non-ASCII character becomes `?`. Tabs become
/// spaces, and newlines are kept only if [keepNewlines] is true (otherwise
/// they become spaces). Other control characters are dropped.
String toPrintableAscii(String text, {bool keepNewlines = false}) =>
    text.splitMapJoin(
      _sgrSequence,
      onMatch: (match) => match[0]!,
      onNonMatch: (segment) {
        final buffer = StringBuffer();
        for (final rune in segment.replaceAll(RegExp(r'\r\n?'), '\n').runes) {
          if (rune >= 0x20 && rune <= 0x7e) {
            buffer.writeCharCode(rune);
          } else if (rune == 0x0a) {
            buffer.write(keepNewlines ? '\n' : ' ');
          } else if (rune == 0x09) {
            buffer.write(' ');
          } else if (rune > 0x9f) {
            buffer.write(_asciiReplacements[rune] ?? '?');
          }
        }
        return buffer.toString();
      },
    );
