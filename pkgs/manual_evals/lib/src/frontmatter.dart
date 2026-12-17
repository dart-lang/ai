// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:yaml/yaml.dart';

/// The YAML frontmatter of a Markdown document, and the text after it.
///
/// The fields are plain maps, lists, and scalars, with text for keys.
typedef Frontmatter = ({Map<String, Object?> fields, String body});

/// Reads the frontmatter that the Markdown document [content] starts with.
///
/// Frontmatter is YAML between a first line of `---` and the next line of
/// `---`. A `---` within a line, such as in a value, doesn't end it.
///
/// Throws a [FormatException] if [content] doesn't start with frontmatter,
/// or if the frontmatter isn't a YAML mapping with text for keys. Empty
/// frontmatter has no fields.
Frontmatter parseFrontmatter(String content) {
  // Some editors start a file with a byte order mark.
  final text = content.startsWith(_byteOrderMark)
      ? content.substring(_byteOrderMark.length)
      : content;
  final opening = _delimiterLine.matchAsPrefix(text);
  if (opening == null) {
    throw const FormatException("The document doesn't start with a `---` line");
  }
  final closing = _delimiterLine.allMatches(text, opening.end).firstOrNull;
  if (closing == null) {
    throw const FormatException('The frontmatter has no closing `---` line');
  }

  // This starts at the end of the first line, so the lines that the YAML
  // parser counts are the lines of the document.
  final yaml = text.substring(opening.end, closing.start);
  final Object? fields;
  try {
    fields = _plain(loadYaml(yaml));
  } on YamlException catch (e) {
    final line = e.span?.start.line;
    throw FormatException(
      "The frontmatter isn't valid YAML"
      '${line == null ? '' : ' (line ${line + 1})'}: ${e.message}',
    );
  }
  return (
    fields: switch (fields) {
      null => const {},
      final Map<String, Object?> fields => fields,
      _ => throw const FormatException(
        "The frontmatter isn't a mapping of keys to values",
      ),
    },
    body: text.substring(closing.end).replaceFirst(_lineBreakPrefix, ''),
  );
}

const _byteOrderMark = '\uFEFF';

/// Matches a line that starts or ends frontmatter: `---`, which whitespace
/// may follow.
final _delimiterLine = RegExp(r'^---[ \t]*$', multiLine: true);

/// Matches the line break at the start of a string, if it starts with one.
final _lineBreakPrefix = RegExp(r'^(?:\r\n|\r|\n)');

/// Returns what the YAML parser read as [node] with plain maps and lists in
/// place of the parser's own.
///
/// Throws a [FormatException] if a key of a map isn't text.
Object? _plain(Object? node) => switch (node) {
  YamlMap() => <String, Object?>{
    for (final MapEntry(:key, :value) in node.entries)
      _keyText(key): _plain(value),
  },
  YamlList() => [for (final item in node) _plain(item)],
  _ => node,
};

String _keyText(Object? key) => switch (key) {
  final String text => text,
  _ => throw FormatException("The frontmatter has a key that isn't text: $key"),
};
