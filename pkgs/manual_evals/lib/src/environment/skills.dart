// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import '../frontmatter.dart';

/// What a skill's `SKILL.md` file says the skill is called and is for.
///
/// The [Agent Skills format](https://agentskills.io) requires both. Agents
/// differ in what they make of a file that leaves one out, for example by
/// naming the skill after its directory, so that's left to whoever reads
/// this.
typedef SkillSummary = ({String? name, String? description});

/// Reads the name and description in the frontmatter of the skill file
/// [content], each trimmed, or `null` if it's missing or blank.
///
/// Throws a [FormatException] if [content] doesn't start with frontmatter
/// (see [parseFrontmatter]), or if the name or description isn't text.
SkillSummary parseSkillFile(String content) {
  final fields = parseFrontmatter(content).fields;
  return (
    name: _text(fields, 'name'),
    description: _text(fields, 'description'),
  );
}

/// The text of the field [key] of [fields], trimmed, or `null` if there is
/// none.
///
/// YAML reads an unquoted value such as `123` or `true` as a number or a
/// boolean. That isn't taken to be text, because agents differ in how they
/// read it.
String? _text(Map<String, Object?> fields, String key) => switch (fields[key]) {
  null => null,
  final String text => switch (text.trim()) {
    '' => null,
    final trimmed => trimmed,
  },
  final other => throw FormatException(
    'The `$key` in the frontmatter must be text, but is `$other`',
  ),
};
