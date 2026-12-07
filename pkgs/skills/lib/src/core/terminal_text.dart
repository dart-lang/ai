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
