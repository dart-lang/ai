// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:manual_evals/src/environment/skills.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('parseSkillFile', () {
    test('reads the name and description', () {
      expect(
        parseSkillFile('''
---
name: example-skill
description: Does a thing. Use it when the thing needs doing.
license: BSD-3-Clause
metadata:
  internal: true
---

# Example
'''),
        (
          name: 'example-skill',
          description: 'Does a thing. Use it when the thing needs doing.',
        ),
      );
    });

    test('trims them, and reads a description on several lines', () {
      expect(
        parseSkillFile('''
---
name: " example-skill "
description: |
  Does a thing.
  Use it when the thing needs doing.
---
'''),
        (
          name: 'example-skill',
          description: 'Does a thing.\nUse it when the thing needs doing.',
        ),
      );
    });

    test('has no name or description when the file gives none', () {
      expect(parseSkillFile('---\n---\n'), (name: null, description: null));
      expect(parseSkillFile('---\nname:\ndescription: " "\n---\n'), (
        name: null,
        description: null,
      ));
      expect(parseSkillFile('---\ndescription: Does a thing.\n---\n'), (
        name: null,
        description: 'Does a thing.',
      ));
    });

    test('throws when the name or description is not text', () {
      for (final (yaml, message) in [
        (
          'name: 123',
          'The `name` in the frontmatter must be text, but is `123`',
        ),
        (
          'name: example\ndescription: [a, b]',
          'The `description` in the frontmatter must be text, but is `[a, b]`',
        ),
      ]) {
        expect(
          () => parseSkillFile('---\n$yaml\n---\n'),
          throwsA(
            isA<FormatException>().having((e) => e.message, 'message', message),
          ),
        );
      }
    });

    test('throws when the file has no frontmatter', () {
      expect(() => parseSkillFile('# Example\n'), throwsFormatException);
    });

    test("reads this package's skills", () {
      final skills = [
        for (final entity in Directory('skills').listSync())
          if (entity is Directory) entity,
      ];
      expect(skills, isNotEmpty);

      for (final skill in skills) {
        final (:name, :description) = parseSkillFile(
          File(p.join(skill.path, 'SKILL.md')).readAsStringSync(),
        );

        // A skill is named after its directory.
        expect(name, p.basename(skill.path));
        expect(description, isNotNull, reason: skill.path);
      }
    });
  });
}
