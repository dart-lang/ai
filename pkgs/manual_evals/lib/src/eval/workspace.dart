// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../environment/finding.dart';
import '../process.dart';

/// Thrown when the workspace for a run of an eval can't be prepared.
final class WorkspaceException(
  /// What went wrong.
  final String message,
) implements Exception {
  @override
  String toString() => message;
}

/// Creates [directory] as the workspace for a run of an eval, and returns
/// the ID of its base commit, which is what [changesSince] compares it to.
///
/// The workspace gets the contents of the directory [source], if one is
/// given, and is made a Git repository of its own, with everything in it
/// committed. What [source]'s own `.gitignore` files ignore is copied but
/// not committed. Its Git repository, if it is one, isn't copied.
///
/// The repository is configured to commit without a signature, as a made-up
/// author, and to store files as they are written. That way, commits made in
/// the workspace during a run work the same whatever the user's Git
/// configuration is.
///
/// [directory] must not exist yet, or be empty: nothing is deleted or
/// overwritten. Git is run with [runProcess], which defaults to starting a
/// process.
///
/// Throws a [WorkspaceException] if [directory] isn't empty, if [source]
/// isn't a directory or contains [directory], if files can't be copied, or
/// if Git can't be run or fails.
Future<String> prepareWorkspace(
  String directory, {
  String? source,
  ProcessRunner? runProcess,
}) async {
  final workspace = Directory(directory);
  try {
    if (workspace.existsSync() && workspace.listSync().isNotEmpty) {
      throw WorkspaceException(
        "The workspace $directory already exists and isn't empty",
      );
    }
    if (source == null) {
      await workspace.create(recursive: true);
    } else {
      if (!Directory(source).existsSync()) {
        throw WorkspaceException("The source $source isn't a directory");
      }
      // Copying a directory into itself wouldn't end.
      final from = p.absolute(source);
      final to = p.absolute(directory);
      if (p.equals(from, to) || p.isWithin(from, to)) {
        throw WorkspaceException(
          "The workspace $directory can't be inside its source, $source",
        );
      }
      await _copyContents(Directory(source), workspace);
    }
  } on FileSystemException catch (e) {
    throw WorkspaceException(
      "Can't create the workspace $directory: ${e.message}"
      '${e.path == null ? '' : ' (${e.path})'}',
    );
  }

  Future<String> git(List<String> arguments) =>
      _git(runProcess ?? defaultProcessRunner, directory, arguments);
  try {
    await git(['init', '--quiet']);
    for (final MapEntry(key: name, :value) in _workspaceConfig.entries) {
      await git(['config', name, value]);
    }
    await git(['add', '--all']);
    await git([
      'commit',
      '--quiet',
      // A workspace without a source has nothing to commit.
      '--allow-empty',
      // The user's hooks are for their own commits.
      '--no-verify',
      '--message',
      _baseCommitMessage,
    ]);
    return (await git(['rev-parse', 'HEAD'])).trim();
  } on _GitException catch (e) {
    throw WorkspaceException(
      "Can't make the workspace $directory a Git repository: ${e.reason}",
    );
  }
}

/// The Git configuration of a workspace's repository (see
/// [prepareWorkspace]).
const _workspaceConfig = {
  'user.name': 'manual_evals',
  'user.email': 'manual_evals@example.com',
  'commit.gpgsign': 'false',
  'core.autocrlf': 'false',
};

const _baseCommitMessage = 'Base of the run';

/// The name of the directory, or file, that makes a directory a Git
/// repository.
const _gitDirectoryName = '.git';

/// Copies what is in [from] into [to], which is created if it doesn't exist,
/// except for Git repositories' own data. Links are copied as links.
Future<void> _copyContents(Directory from, Directory to) async {
  await to.create(recursive: true);
  await for (final entity in from.list(followLinks: false)) {
    final name = p.basename(entity.path);
    if (name == _gitDirectoryName) continue;
    final target = p.join(to.path, name);
    switch (entity) {
      case Directory():
        await _copyContents(entity, Directory(target));
      case File():
        await entity.copy(target);
      case Link():
        await Link(target).create(await entity.target());
    }
  }
}

/// How a file in a workspace differs from the base commit.
enum FileChangeKind { added, modified, deleted }

/// A file in a workspace that differs from the base commit.
final class const FileChange({
  /// The file's path relative to the workspace, with `/` between its parts.
  required final String path,

  /// How the file differs.
  required final FileChangeKind kind,

  /// The number of lines that were added to the file, or `null` if it isn't
  /// text.
  final int? linesAdded,

  /// The number of lines that were removed from the file, or `null` if it
  /// isn't text.
  final int? linesRemoved,
});

/// Finds the files in the workspace [directory] that differ from the commit
/// [baseCommit], which [prepareWorkspace] returned, in order of their paths.
///
/// A file differs whether or not the change to it has been committed, so
/// work that a run committed is found too. A file that was added and then
/// deleted doesn't differ. Files that the workspace's `.gitignore` files
/// ignore, such as build output, are left out.
///
/// The workspace isn't changed, not even its Git index. Git is run with
/// [runProcess], which defaults to starting a process.
///
/// The changes are [Unknown] if Git can't be run or fails, for example
/// because the workspace is no longer a repository with [baseCommit] in it.
Future<Finding<List<FileChange>>> changesSince(
  String directory,
  String baseCommit, {
  ProcessRunner? runProcess,
}) async {
  Future<String> git(List<String> arguments) =>
      _git(runProcess ?? defaultProcessRunner, directory, arguments);
  // Compares the base commit to the files as they are now. Git only looks
  // at the files it tracks, so the untracked ones are listed separately.
  Future<List<String>> diff(String format) async => _records(
    await git([
      'diff',
      format,
      // Records end with a NUL, and paths are as they are, not quoted.
      '-z',
      // A renamed file is reported as one deleted and one added.
      '--no-renames',
      // The user's diff tools don't change what is reported.
      '--no-ext-diff',
      '--no-textconv',
      baseCommit,
      '--',
    ]),
  );

  final List<String> kinds;
  final List<String> counts;
  final List<String> untracked;
  try {
    kinds = await diff('--name-status');
    counts = await diff('--numstat');
    untracked = _records(
      await git(['ls-files', '--others', '--exclude-standard', '-z']),
    );
  } on _GitException catch (e) {
    return Unknown(e.reason);
  }

  // A record of `--numstat` is the lines added, the lines removed, and the
  // path, with tabs between them. The counts of a binary file are `-`.
  final lineCounts = {
    for (final record in counts)
      if (record.split('\t') case [final added, final removed, ...final path])
        path.join('\t'): (int.tryParse(added), int.tryParse(removed)),
  };
  final changes = [
    // The records of `--name-status` are in pairs: a status, then a path.
    for (var i = 0; i + 1 < kinds.length; i += 2)
      FileChange(
        path: kinds[i + 1],
        kind: switch (kinds[i]) {
          'A' => FileChangeKind.added,
          'D' => FileChangeKind.deleted,
          // This includes a file that became a link, or the reverse.
          _ => FileChangeKind.modified,
        },
        linesAdded: lineCounts[kinds[i + 1]]?.$1,
        linesRemoved: lineCounts[kinds[i + 1]]?.$2,
      ),
    for (final path in untracked) _untrackedFile(directory, path),
  ]..sort((a, b) => a.path.compareTo(b.path));
  return Known(changes, Evidence.observedNow);
}

/// The change that is the file at [path] in the workspace [directory], which
/// Git doesn't track, having been added.
FileChange _untrackedFile(String directory, String path) {
  final lines = _lineCount(p.joinAll([directory, ...path.split('/')]));
  return FileChange(
    path: path,
    kind: FileChangeKind.added,
    linesAdded: lines,
    linesRemoved: lines == null ? null : 0,
  );
}

/// Splits the [output] of a Git command run with `-z` into its records.
List<String> _records(String output) => [
  for (final record in output.split('\x00'))
    if (record.isNotEmpty) record,
];

/// The number of lines in the file at [path], or `null` if it isn't a text
/// file or can't be read.
///
/// This counts the way Git does for the files it tracks: a file with a NUL
/// byte near its start isn't text, and a last line counts whether or not a
/// line break ends it.
int? _lineCount(String path) {
  const lineFeed = 0x0A;
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final bytes = File(path).readAsBytesSync();
    if (bytes.take(_binaryCheckLength).contains(0)) return null;
    if (bytes.isEmpty) return 0;
    final lineFeeds = bytes.where((byte) => byte == lineFeed).length;
    return bytes.last == lineFeed ? lineFeeds : lineFeeds + 1;
  } on FileSystemException {
    return null;
  }
}

/// The number of bytes at the start of a file that Git checks for a NUL byte
/// to tell whether the file is binary.
const _binaryCheckLength = 8000;

/// Why a Git command didn't give a result, as a phrase to show after
/// "unknown" or in a message.
final class _GitException(final String reason) implements Exception;

/// Runs Git in [directory] with [arguments], using [runProcess], and returns
/// what it prints.
///
/// Throws a [_GitException] if Git can't be run or exits with an error.
Future<String> _git(
  ProcessRunner runProcess,
  String directory,
  List<String> arguments,
) async {
  final ProcessResult result;
  try {
    result = await runProcess(_gitExecutable, ['-C', directory, ...arguments]);
  } on ProcessException catch (e) {
    throw _GitException("can't run `$_gitExecutable`: ${e.message}");
  }
  if (result.exitCode != 0) {
    final reason = firstLine(result.stderr);
    throw _GitException(
      '`$_gitExecutable ${arguments.first}` exited with code '
      '${result.exitCode}${reason == null ? '' : ': $reason'}',
    );
  }
  return '${result.stdout}';
}

const _gitExecutable = 'git';
