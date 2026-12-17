// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/src/frontmatter.dart';
import 'package:test/test.dart';

Matcher _throwsFormatException(Object? message) => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', message),
);

void main() {
  test('reads the fields and the text after them', () {
    final (:fields, :body) = parseFrontmatter('''
---
name: example
count: 3
---

# Title

Text.
''');

    expect(fields, {'name': 'example', 'count': 3});
    expect(body, '\n# Title\n\nText.\n');
  });

  test('reads nested values as plain maps and lists', () {
    final fields = parseFrontmatter('''
---
assertions:
  output: "ONE"
  servers:
    - first
    - second
description: >-
  Folded
  text.
---
''').fields;

    expect(fields, {
      'assertions': {
        'output': 'ONE',
        'servers': ['first', 'second'],
      },
      'description': 'Folded text.',
    });
    expect(fields['assertions'], isA<Map<String, Object?>>());
  });

  test('is ended only by a line of ---', () {
    final (:fields, :body) = parseFrontmatter('''
---
description: before --- after
other: "---"
---
Text.

---

More.
''');

    expect(fields, {'description': 'before --- after', 'other': '---'});
    expect(body, 'Text.\n\n---\n\nMore.\n');
  });

  test('has no fields when it is empty', () {
    final (:fields, :body) = parseFrontmatter('---\n---\nText.');

    expect(fields, isEmpty);
    expect(body, 'Text.');
    expect(parseFrontmatter('---\n# Only a comment.\n---').fields, isEmpty);
  });

  test('has no body when nothing follows it', () {
    expect(parseFrontmatter('---\na: 1\n---').body, isEmpty);
    expect(parseFrontmatter('---\na: 1\n---\n').body, isEmpty);
  });

  test('reads a document with Windows line endings', () {
    final (:fields, :body) = parseFrontmatter(
      '---\r\nname: example\r\n---\r\nText.\r\n',
    );

    expect(fields, {'name': 'example'});
    expect(body, 'Text.\r\n');
  });

  test('allows a byte order mark, and whitespace after ---', () {
    final (:fields, :body) = parseFrontmatter(
      '\uFEFF--- \nname: example\n---\t\nText.',
    );

    expect(fields, {'name': 'example'});
    expect(body, 'Text.');
  });

  test('throws when the document does not start with frontmatter', () {
    for (final content in [
      '',
      '# Title\n',
      '\n---\nname: example\n---\n',
      '--- name: example\n---\n',
      '----\nname: example\n----\n',
    ]) {
      expect(
        () => parseFrontmatter(content),
        _throwsFormatException("The document doesn't start with a `---` line"),
        reason: content,
      );
    }
  });

  test('throws when the frontmatter is not ended', () {
    for (final content in ['---', '---\nname: example\n', '---\nname: ---']) {
      expect(
        () => parseFrontmatter(content),
        _throwsFormatException('The frontmatter has no closing `---` line'),
        reason: content,
      );
    }
  });

  test('throws when the frontmatter is not valid YAML, saying where', () {
    expect(
      () => parseFrontmatter('---\nname: example\nitems: [1, 2\n---\n'),
      _throwsFormatException(
        startsWith("The frontmatter isn't valid YAML (line 4): "),
      ),
    );
    // A key can't be given twice.
    expect(
      () => parseFrontmatter('---\nname: one\nname: two\n---\n'),
      _throwsFormatException(
        startsWith("The frontmatter isn't valid YAML (line 3): "),
      ),
    );
  });

  test('throws when the frontmatter is not a mapping', () {
    for (final yaml in ['- one\n- two', 'just text', '3']) {
      expect(
        () => parseFrontmatter('---\n$yaml\n---\n'),
        _throwsFormatException(
          "The frontmatter isn't a mapping of keys to values",
        ),
        reason: yaml,
      );
    }
  });

  test('throws when a key is not text', () {
    expect(
      () => parseFrontmatter('---\n1: one\n---\n'),
      _throwsFormatException("The frontmatter has a key that isn't text: 1"),
    );
    expect(
      () => parseFrontmatter('---\nouter:\n  true: yes\n---\n'),
      _throwsFormatException("The frontmatter has a key that isn't text: true"),
    );
  });
}
