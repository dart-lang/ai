// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

import 'diagnostics.dart';

void main() {
  const error = DiagnosticSeverity.error;
  const warning = DiagnosticSeverity.warning;
  const info = DiagnosticSeverity.info;

  /// The report on code with [diagnostics].
  String report(List<Diagnostic> diagnostics) => formatCodeQualityReport(
    CodeAnalysis(directory: '/work/project', diagnostics: diagnostics),
  );

  /// The items listed in the section of [text] with [heading].
  List<String> section(String text, String heading) {
    final lines = text.split('\n');
    final start = lines.indexOf('## $heading');
    expect(start, isNot(-1), reason: 'No "$heading" section in:\n$text');
    return [...lines.skip(start + 2).takeWhile((line) => line.isNotEmpty)];
  }

  test('reports the grade, the counts, and the problems', () {
    final diagnostics = [
      problem(
        warning,
        code: 'unused_import',
        path: 'lib/b.dart',
        line: 2,
        column: 8,
        message: 'Unused import.',
        documentation: 'https://dart.dev/diagnostics/unused_import',
      ),
      problem(info, code: 'todo', path: 'lib/b.dart', line: 9),
      problem(info, code: 'todo', path: 'lib/a.dart', line: 4),
    ];

    expect(report(diagnostics), '''
# Code quality

Grade: **B**

Problems that the Dart analyzer reported in `/work/project`:

| Severity | Problems |
| :-- | --: |
| Errors | 0 |
| Warnings | 1 |
| Infos | 2 |
| **Total** | 3 |

## Most frequent problems

- `todo` (2)
- `unused_import` (1)

## Files with the most problems

- `lib/b.dart` (2)
- `lib/a.dart` (1)

## Problems

- `lib/b.dart:2:8` warning [`unused_import`](https://dart.dev/diagnostics/unused_import): Unused import.
- `lib/a.dart:4:1` info `todo`: A problem.
- `lib/b.dart:9:1` info `todo`: A problem.
''');
  });

  test('reports code without problems', () {
    expect(report([]), '''
# Code quality

Grade: **A+**

Problems that the Dart analyzer reported in `/work/project`:

| Severity | Problems |
| :-- | --: |
| Errors | 0 |
| Warnings | 0 |
| Infos | 0 |
| **Total** | 0 |
''');
  });

  test('lists the most serious problems first, then by location and code', () {
    final problems = section(
      report([
        problem(info, path: 'a.dart'),
        problem(error, path: 'b.dart', line: 7),
        problem(warning, path: 'a.dart'),
        problem(error, path: 'b.dart', line: 3, column: 9),
        problem(error, path: 'b.dart', line: 3, column: 2, code: 'second'),
        problem(error, path: 'b.dart', line: 3, column: 2, code: 'first'),
        problem(error, path: 'a.dart', line: 5),
      ]),
      'Problems',
    );

    expect(problems, [
      startsWith('- `a.dart:5:1` error'),
      startsWith('- `b.dart:3:2` error `first`'),
      startsWith('- `b.dart:3:2` error `second`'),
      startsWith('- `b.dart:3:9` error'),
      startsWith('- `b.dart:7:1` error'),
      startsWith('- `a.dart:1:1` warning'),
      startsWith('- `a.dart:1:1` info'),
    ]);
  });

  group('lists', () {
    const maxRankedItems = 2;
    const maxListedProblems = 3;

    /// The report, with the limits above, on code with [codes] different
    /// codes in [files] different files, and [problems] problems in all.
    String reportWith({
      required int codes,
      required int files,
      required int problems,
    }) => formatCodeQualityReport(
      CodeAnalysis(
        directory: '/work/project',
        diagnostics: [
          for (var i = 0; i < problems; i++)
            problem(
              info,
              code: 'code_${i % codes}',
              path: 'file_${i % files}.dart',
            ),
        ],
      ),
      maxRankedItems: maxRankedItems,
      maxListedProblems: maxListedProblems,
    );

    test('that are at their limit are shown in full', () {
      final text = reportWith(
        codes: maxRankedItems,
        files: maxRankedItems,
        problems: maxListedProblems,
      );

      expect(
        section(text, 'Most frequent problems'),
        hasLength(maxRankedItems),
      );
      expect(
        section(text, 'Files with the most problems'),
        hasLength(maxRankedItems),
      );
      expect(section(text, 'Problems'), hasLength(maxListedProblems));
      expect(text, isNot(contains('more')));
    });

    test('that are over their limit are cut short, and say by how much', () {
      final text = reportWith(
        codes: maxRankedItems + 3,
        files: maxRankedItems + 2,
        problems: maxListedProblems + 4,
      );

      for (final (heading, limit, leftOut) in [
        ('Most frequent problems', maxRankedItems, 3),
        ('Files with the most problems', maxRankedItems, 2),
        ('Problems', maxListedProblems, 4),
      ]) {
        final items = section(text, heading);

        expect(items, hasLength(limit + 1), reason: heading);
        expect(items.last, '- …and $leftOut more', reason: heading);
      }
    });

    test('are cut short by default', () {
      const count = 1000;
      final text = report([
        for (var i = 0; i < count; i++)
          problem(info, code: 'code_$i', path: 'file_$i.dart'),
      ]);

      for (final heading in [
        'Most frequent problems',
        'Files with the most problems',
        'Problems',
      ]) {
        final items = section(text, heading);

        expect(items.length, lessThan(count), reason: heading);
        expect(items.last, matches(r'^- …and [\d,]+ more$'), reason: heading);
      }
    });
  });

  test('shows messages on one line, with the Markdown in them escaped', () {
    final problems = section(
      report([problem(error, message: "A 'List<int>'\n  isn't a 'Set<int>'.")]),
      'Problems',
    );

    expect(problems.single, endsWith(r": A 'List\<int>' isn't a 'Set\<int>'."));
  });

  test('shows the code of a problem without documentation as it is', () {
    final problems = section(
      report([problem(error, code: 'undocumented')]),
      'Problems',
    );

    expect(problems.single, '- `a.dart:1:1` error `undocumented`: A problem.');
  });
}
