// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:io/ansi.dart' as ansi;

/// Interface for showing dialogs.
///
/// Implement [EnhancedDialogSupport] to support richer options like
/// descriptions.
abstract interface class DialogSupport {
  /// Shows a single select dialog with the given [options].
  ///
  /// Returns the index of the selected option, or null if the dialog was
  /// cancelled or not implemented.
  ///
  /// The [title] will be shown in an implementation specific way if given.
  Future<int?> showSingleSelectDialog(List<String> options, {String? title});

  /// Shows a multi select dialog with the given [options].
  ///
  /// Returns the indices of the selected options, or null if the dialog was
  /// cancelled or not implemented.
  ///
  /// The [title] will be shown in an implementation specific way if given.
  ///
  /// If given, [initialSelected] are the initially selected indices.
  Future<Set<int>?> showMultiSelectDialog(
    List<String> options, {
    String? title,
    Set<int> initialSelected = const {},
  });
}

/// An option in an [EnhancedDialogSupport] dialog.
final class SelectOption {
  /// The display text for this option.
  final String label;

  /// Optional details about this option (e.g. shown on hover).
  ///
  /// May contain newlines and ANSI styling.
  final String? description;

  const SelectOption(this.label, {this.description});
}

/// A [DialogSupport] that accepts [SelectOption]s with descriptions.
abstract interface class EnhancedDialogSupport extends DialogSupport {
  /// Like [showSingleSelectDialog], but takes [SelectOption]s.
  Future<int?> showEnhancedSingleSelectDialog(
    List<SelectOption> options, {
    String? title,
  });

  /// Like [showMultiSelectDialog], but takes [SelectOption]s.
  Future<Set<int>?> showEnhancedMultiSelectDialog(
    List<SelectOption> options, {
    String? title,
    Set<int> initialSelected = const {},
  });
}

/// Helpers to show [SelectOption] dialogs on any [DialogSupport], falling back
/// to plain labels when [EnhancedDialogSupport] is not implemented.
extension SelectOptionDialogs on DialogSupport {
  /// Uses [EnhancedDialogSupport.showEnhancedSingleSelectDialog] when
  /// supported, falling back to [showSingleSelectDialog].
  Future<int?> showSingleSelectOptionsDialog(
    List<SelectOption> options, {
    String? title,
  }) => switch (this) {
    final EnhancedDialogSupport enhanced =>
      enhanced.showEnhancedSingleSelectDialog(options, title: title),
    _ => showSingleSelectDialog([
      for (final o in options) o.label,
    ], title: title),
  };

  /// Uses [EnhancedDialogSupport.showEnhancedMultiSelectDialog] when
  /// supported, falling back to [showMultiSelectDialog].
  Future<Set<int>?> showMultiSelectOptionsDialog(
    List<SelectOption> options, {
    String? title,
    Set<int> initialSelected = const {},
  }) => switch (this) {
    final EnhancedDialogSupport enhanced =>
      enhanced.showEnhancedMultiSelectDialog(
        options,
        title: title,
        initialSelected: initialSelected,
      ),
    _ => showMultiSelectDialog(
      [for (final o in options) o.label],
      title: title,
      initialSelected: initialSelected,
    ),
  };
}

/// Formats [skillName] for display in CLI dialogs by emphasizing (bolding)
/// the actual skill name portion (the part after the package name or prefix).
///
/// For example:
/// - `formatSkillName('foo-bar', packageName: 'foo')` -> `'foo-'` + bold `'bar'`
/// - `formatSkillName('foo-bar-baz')` -> `'foo-'` + bold `'bar-baz'`
/// - `formatSkillName('simple')` -> bold `'simple'`
String formatSkillName(String skillName, {String? packageName}) {
  final prefix = _getSkillPrefix(skillName, packageName: packageName);
  if (prefix.isEmpty) {
    return ansi.styleBold.wrap(skillName) ?? skillName;
  }
  final rest = skillName.substring(prefix.length);
  final boldRest = ansi.styleBold.wrap(rest) ?? rest;
  return '$prefix$boldRest';
}

String _getSkillPrefix(String skillName, {String? packageName}) {
  if (packageName != null && packageName.isNotEmpty) {
    final pkgPrefix = '$packageName-';
    if (skillName.startsWith(pkgPrefix)) {
      return pkgPrefix;
    }
  }
  if (skillName.startsWith('flutter-')) {
    return 'flutter-';
  }
  if (skillName.startsWith('dart-')) {
    return 'dart-';
  }
  return '';
}
