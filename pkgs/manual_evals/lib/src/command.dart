// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';

import 'code_analysis.dart';
import 'environment/environment.dart';
import 'loading.dart';
import 'process.dart';
import 'sources/antigravity/environments.dart';
import 'transcript.dart';

/// The exit code of a tool that did what it was asked to.
const _exitSuccess = 0;

/// The exit code of a tool that couldn't load what it reports on.
const _exitFailure = 1;

/// The exit code of a tool that was given arguments it can't use.
///
/// This is `EX_USAGE` in BSD's `sysexits.h`.
const _exitUsage = 64;

/// Runs a command-line tool that reports on a conversation tree, and returns
/// its exit code.
///
/// [args] may contain a conversation ID, `-h` or `--help`, and the options of
/// [parser], which must not define `help`. Without an ID, the current
/// conversation of the first of [sources] that has one is used.
///
/// The tree is loaded from [sources] (which defaults to
/// [defaultTranscriptSources]) and passed to [report] with the parsed [args]
/// and [out], and [report]'s result is returned. If there is no tree to
/// report on, this returns:
///
/// - [_exitSuccess] after writing the usage to [out] for `--help`.
/// - [_exitUsage] after writing a message and the usage to [err] if [args]
///   are invalid, or a message if there is no conversation ID.
/// - [_exitFailure] after writing a message to [err] if the tree can't be
///   loaded.
///
/// The usage is [usage] followed by the help for each option. [out] and [err]
/// default to [stdout] and [stderr].
///
/// This returns the exit code rather than setting [exitCode], so that tests
/// can run a tool in their own process.
Future<int> runConversationCommand(
  List<String> args, {
  required String usage,
  ArgParser? parser,
  List<TranscriptSource>? sources,
  StringSink? out,
  StringSink? err,
  required FutureOr<int> Function(
    ConversationTree tree,
    ArgResults options,
    StringSink out,
  )
  report,
}) {
  final searched = sources ?? defaultTranscriptSources();
  return _runOnConversation(
    args,
    usage: usage,
    parser: parser,
    out: out,
    err: err,
    currentConversationId: () => resolveConversationId(null, sources: searched),
    command: (conversationId, options, out, err) async {
      final ConversationTree tree;
      try {
        tree = await loadConversationTree(conversationId, sources: searched);
      } on TranscriptNotFoundException catch (e) {
        err.writeln(e);
        return _exitFailure;
      } on FileSystemException catch (e) {
        err.writeln("Can't read the transcript of $conversationId: $e");
        return _exitFailure;
      }
      return report(tree, options, out);
    },
  );
}

/// Runs a command-line tool that reports on the environment that a
/// conversation ran in, and returns its exit code.
///
/// [args] may contain a conversation ID. Without one, the current
/// conversation of [source] is used. [source] defaults to an
/// [AntigravityEnvironmentSource].
///
/// The environment is loaded from [source] and passed to [report] with the
/// parsed [args] and [out], and [report]'s result is returned. The parts of
/// the environment that couldn't be learned are unknown.
///
/// The options, [usage], [out], and [err] are as for
/// [runConversationCommand], and so are the exit codes when there is no
/// environment to report on. Nothing being known about the conversation, for
/// example because the agent's runtime can't be reached, is a failure to
/// load its environment.
Future<int> runEnvironmentCommand(
  List<String> args, {
  required String usage,
  ArgParser? parser,
  EnvironmentSource? source,
  StringSink? out,
  StringSink? err,
  required FutureOr<int> Function(
    AgentEnvironment environment,
    ArgResults options,
    StringSink out,
  )
  report,
}) {
  final asked = source ?? AntigravityEnvironmentSource();
  return _runOnConversation(
    args,
    usage: usage,
    parser: parser,
    out: out,
    err: err,
    currentConversationId: () => asked.currentConversationId,
    command: (conversationId, options, out, err) async {
      final environment = await asked.loadEnvironment(conversationId);
      final reasons = environment.reasonsNothingIsKnown;
      if (reasons.isNotEmpty) {
        err.writeln(
          'Nothing is known about the environment of conversation '
          '$conversationId: ${reasons.join('; ')}',
        );
        return _exitFailure;
      }
      return report(environment, options, out);
    },
  );
}

/// Parses [args] and runs [command] with the ID of the conversation they ask
/// about, which is the one that [currentConversationId] returns if they
/// don't name one, and with the options and the sinks to write to.
///
/// Returns [command]'s result, unless [args] ask for help, are invalid, or
/// there is no conversation ID (see [runConversationCommand]).
Future<int> _runOnConversation(
  List<String> args, {
  required String usage,
  required ArgParser? parser,
  required StringSink? out,
  required StringSink? err,
  required String? Function() currentConversationId,
  required FutureOr<int> Function(
    String conversationId,
    ArgResults options,
    StringSink out,
    StringSink err,
  )
  command,
}) => _runCommand(
  args,
  usage: usage,
  parser: parser,
  out: out,
  err: err,
  command: (options, out, err, usageError) {
    if (options.rest.length > 1) {
      return usageError(
        'Expected at most one conversation ID: ${options.rest}',
      );
    }
    final conversationId = switch (options.rest.firstOrNull?.trim()) {
      final id? when id.isNotEmpty => id,
      _ => currentConversationId(),
    };
    if (conversationId == null) {
      err.writeln(
        'No conversation ID given, and no current conversation detected.',
      );
      return _exitUsage;
    }
    return command(conversationId, options, out, err);
  },
);

/// Runs a command-line tool that reports on the Dart code in a directory, and
/// returns its exit code.
///
/// [args] must contain one directory, unless they ask for help. The code in
/// it is analyzed with [analyzeCode], which runs the Dart analyzer with
/// [runProcess], and the analysis is passed to [report] with the parsed
/// [args] and [out]. [report]'s result is returned.
///
/// The options, [usage], [out], and [err] are as for
/// [runConversationCommand], and so are the exit codes when there is no
/// analysis to report on. The code not being analyzed, for example because
/// the directory has no Dart files, is a failure to load it.
Future<int> runCodeAnalysisCommand(
  List<String> args, {
  required String usage,
  ArgParser? parser,
  ProcessRunner? runProcess,
  StringSink? out,
  StringSink? err,
  required FutureOr<int> Function(
    CodeAnalysis analysis,
    ArgResults options,
    StringSink out,
  )
  report,
}) => _runCommand(
  args,
  usage: usage,
  parser: parser,
  out: out,
  err: err,
  command: (options, out, err, usageError) async {
    final String directory;
    switch (options.rest) {
      case [final only]:
        directory = only;
      case []:
        return usageError('No directory given.');
      case final several:
        return usageError('Expected one directory: $several');
    }

    final CodeAnalysis analysis;
    try {
      analysis = await analyzeCode(directory, runProcess: runProcess);
    } on CodeAnalysisException catch (e) {
      err.writeln(e.message);
      return _exitFailure;
    }
    return report(analysis, options, out);
  },
);

/// Parses [args] and runs [command] with the options, the sinks to write to,
/// and a function that reports a mistake in [args] and returns the exit code
/// for one.
///
/// Returns [command]'s result, unless [args] ask for help or can't be parsed
/// (see [runConversationCommand]).
Future<int> _runCommand(
  List<String> args, {
  required String usage,
  required ArgParser? parser,
  required StringSink? out,
  required StringSink? err,
  required FutureOr<int> Function(
    ArgResults options,
    StringSink out,
    StringSink err,
    int Function(String message) usageError,
  )
  command,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  // This parses [args] itself, rather than taking `ArgResults`, so that parse
  // errors are reported in one place, and so that skill scripts without
  // options of their own don't need to depend on `package:args`.
  final argParser = (parser ?? ArgParser())
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Print this usage information.',
    );
  final fullUsage = '$usage\n\n${argParser.usage}';

  int usageError(String message) {
    errors
      ..writeln(message)
      ..writeln()
      ..writeln(fullUsage);
    return _exitUsage;
  }

  final ArgResults options;
  try {
    options = argParser.parse(args);
  } on FormatException catch (e) {
    return usageError(e.message);
  }
  if (options.flag('help')) {
    output.writeln(fullUsage);
    return _exitSuccess;
  }
  return command(options, output, errors, usageError);
}
