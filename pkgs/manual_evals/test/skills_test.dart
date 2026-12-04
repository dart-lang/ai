// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  // Nothing else checks a skill's instructions against its scripts, so a
  // renamed script would leave instructions that agents can't follow.
  test('each skill tells agents how to run its scripts', () {
    final scripts = [
      for (final skill in Directory('skills').listSync().whereType<Directory>())
        if (Directory(p.join(skill.path, 'scripts')) case final directory
            when directory.existsSync())
          for (final script in directory.listSync().whereType<File>())
            if (p.extension(script.path) == '.dart') (skill.path, script.path),
    ];
    expect(scripts, isNotEmpty, reason: 'Run the tests from the package.');

    for (final (skill, script) in scripts) {
      expect(
        File(p.join(skill, 'SKILL.md')).readAsStringSync(),
        contains('dart run scripts/${p.basename(script)}'),
        reason: "$skill's SKILL.md doesn't say how to run $script.",
      );
    }
  });
}
