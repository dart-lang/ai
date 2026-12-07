// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'code_analysis.dart';
import 'text.dart';

/// The most codes, and the most files, that [formatCodeQualityReport] lists
/// by default.
const _defaultMaxRankedItems = 10;

/// The most problems that [formatCodeQualityReport] lists by default.
const _defaultMaxListedProblems = 20;

/// Returns a Markdown report of the quality of the code in [analysis].
///
/// The report starts with the code's grade. For code without problems, it
/// then only says that there are none. Otherwise it has the number of
/// problems with each severity, and lists the most frequent ones, the files
/// with the most, and the problems themselves, the most serious first.
///
/// Long lists are cut short, and say how much was left out. At most
/// [maxRankedItems] codes and as many files are listed, and at most
/// [maxListedProblems] problems. Neither limit can be negative.
String formatCodeQualityReport(
  CodeAnalysis analysis, {
  int maxRankedItems = _defaultMaxRankedItems,
  int maxListedProblems = _defaultMaxListedProblems,
}) {
  assert(maxRankedItems >= 0 && maxListedProblems >= 0);
  final directory = codeSpan(analysis.directory);
  final lines = [
    '# Code quality',
    '',
    'Grade: **${analysis.grade.label}**',
    '',
  ];
  if (analysis.diagnostics.isEmpty) {
    lines.add('The Dart analyzer reported no problems in $directory.');
  } else {
    final mostSeriousFirst = [...analysis.diagnostics]
      ..sort(_bySeverityThenLocation);
    lines.addAll([
      'Problems that the Dart analyzer reported in $directory:',
      '',
      markdownTable(
        ['Severity', 'Problems'],
        [
          for (final severity in DiagnosticSeverity.values)
            [_rowLabel(severity), formatNumber(analysis.count(severity))],
          ['**Total**', formatNumber(analysis.diagnostics.length)],
        ],
      ).trimRight(),
      ..._listSection('Most frequent problems', [
        ...analysis.countsByCode.entries.map(_formatCount),
      ], limit: maxRankedItems),
      ..._listSection('Files with the most problems', [
        ...analysis.countsByPath.entries.map(_formatCount),
      ], limit: maxRankedItems),
      ..._listSection('Problems', [
        ...mostSeriousFirst.map(_formatDiagnostic),
      ], limit: maxListedProblems),
    ]);
  }
  return '${lines.join('\n')}\n';
}

/// Returns the lines of a section with [heading] that lists the first [limit]
/// of [items], and says how many it left out, if any.
List<String> _listSection(
  String heading,
  List<String> items, {
  required int limit,
}) {
  final leftOut = items.length - limit;
  return [
    '',
    '## $heading',
    '',
    for (final item in items.take(limit)) '- $item',
    if (leftOut > 0) '- …and ${formatNumber(leftOut)} more',
  ];
}

/// The label of the row that counts the problems with [severity].
String _rowLabel(DiagnosticSeverity severity) => switch (severity) {
  DiagnosticSeverity.error => 'Errors',
  DiagnosticSeverity.warning => 'Warnings',
  DiagnosticSeverity.info => 'Infos',
};

/// Formats the number of problems with a code or in a file, from an entry of
/// [CodeAnalysis.countsByCode] or [CodeAnalysis.countsByPath].
String _formatCount(MapEntry<String, int> entry) {
  final MapEntry(key: codeOrPath, value: count) = entry;
  return '${codeSpan(codeOrPath)} (${formatNumber(count)})';
}

/// Formats [diagnostic] as its location, severity, and code, which links to
/// its documentation if it has any, followed by its message.
String _formatDiagnostic(Diagnostic diagnostic) {
  final Diagnostic(
    :path,
    :line,
    :column,
    :severity,
    :code,
    :message,
    :documentation,
  ) = diagnostic;
  final location = codeSpan('$path:$line:$column');
  final codeLink = switch (documentation) {
    final url? => '[${codeSpan(code)}]($url)',
    null => codeSpan(code),
  };
  return '$location ${severity.name} $codeLink: '
      '${escapeMarkdown(oneLine(message))}';
}

/// Orders diagnostics with the most serious first, then by where they are,
/// then by code, so that the order doesn't depend on how they were reported.
int _bySeverityThenLocation(Diagnostic a, Diagnostic b) {
  // [DiagnosticSeverity]'s values are in order, with the most serious first.
  var order = a.severity.index.compareTo(b.severity.index);
  if (order == 0) order = a.path.compareTo(b.path);
  if (order == 0) order = a.line.compareTo(b.line);
  if (order == 0) order = a.column.compareTo(b.column);
  if (order == 0) order = a.code.compareTo(b.code);
  return order;
}
