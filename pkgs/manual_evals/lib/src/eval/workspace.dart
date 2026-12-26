// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:path/path.dart' as p;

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
/// the ID of its base commit, which the run's changes are found against.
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

/// Why a Git command didn't give a result, as a phrase to show in a
/// message.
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
