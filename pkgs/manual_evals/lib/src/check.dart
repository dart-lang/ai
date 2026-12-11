// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'sources/antigravity/runtime.dart';
import 'trajectory.dart';
import 'transcript.dart';

/// Returns the problems that suggest the transcripts in [tree] weren't fully
/// understood.
///
/// Transcripts are read leniently, so this is how to detect changes to an
/// agent's transcript format. Run it on a real conversation, ideally one with
/// subagents.
///
/// The problems are [ConversationTree.warnings], followed by:
///
/// - Transcripts with steps but no [StepType.plannerResponse] steps.
/// - Model calls without exactly one result per tool call (see
///   [pairToolResults]). The last model call in a transcript may still be
///   running, so it is only checked for extra results.
/// - No model call in the tree recording token usage.
/// - Signs that tools, their arguments, or the text of their results have
///   been renamed or reworded. Reports on tool calls rely on these, and go
///   wrong without failing when they change:
///   - Results that report an exit code for calls without a recognized
///     command argument.
///   - Results that are still running, other than the last model call's, but
///     aren't recognized background tasks.
///   - Tools that look like they edit files but aren't known to, and calls to
///     file-editing tools without a recognizable path.
///   - Arguments that look like paths but aren't known path arguments.
///     Reports still show these paths, so this is how a renamed path argument
///     gets noticed.
///   - No command in the tree reporting an exit code, or no background task
///     reporting a result.
List<TranscriptWarning> checkTranscriptFormat(ConversationTree tree) => [
  ...tree.warnings,
  for (final transcript in tree.transcripts) ..._checkTranscript(transcript),
  if (!tree.transcripts.any(
    (transcript) => transcript.steps.any(_recordsTokenUsage),
  ))
    TranscriptWarning(
      tree.root.conversationId,
      'No model call in the conversation or its subagents recorded token '
      'usage.',
    ),
  ..._checkToolConventions(tree),
];

Iterable<TranscriptWarning> _checkTranscript(
  ConversationTranscript transcript,
) sync* {
  final id = transcript.conversationId;
  if (transcript.steps.isEmpty) return;
  if (!transcript.steps.any((step) => step.type == StepType.plannerResponse)) {
    yield TranscriptWarning(id, 'No PLANNER_RESPONSE steps.');
    return;
  }

  final calls = _ModelCall.all(transcript.steps).toList();
  for (final (index, call) in calls.indexed) {
    final isLast = index == calls.length - 1;
    if (call.resultCount > call.toolCallCount ||
        (call.resultCount < call.toolCallCount && !isLast)) {
      yield TranscriptWarning(
        id,
        'Found ${_count(call.resultCount, 'tool result')} for '
        '${_count(call.toolCallCount, 'tool call')}.',
        stepIndex: call.stepIndex,
      );
    }
  }
}

String _count(int count, String noun) => '$count $noun${count == 1 ? '' : 's'}';

bool _recordsTokenUsage(TranscriptStep step) =>
    step.type == StepType.plannerResponse && step.recordsTokenUsage;

/// A model call and the number of tool results that follow it.
final class _ModelCall {
  final int? stepIndex;
  final int toolCallCount;
  int resultCount = 0;

  _ModelCall(TranscriptStep step)
    : stepIndex = step.stepIndex,
      toolCallCount = step.toolCallNames.length;

  /// Returns the model calls in [steps], counting results the way
  /// [pairToolResults] pairs them, except that results beyond a call's tool
  /// calls are counted too, so that they can be reported.
  static Iterable<_ModelCall> all(List<TranscriptStep> steps) sync* {
    _ModelCall? current;
    for (final step in steps) {
      if (step.type == StepType.plannerResponse) {
        if (current != null) yield current;
        current = _ModelCall(step);
      } else if (current != null &&
          (step.isToolResult ||
              (step.type == StepType.errorMessage &&
                  current.resultCount < current.toolCallCount))) {
        current.resultCount++;
      }
    }
    if (current != null) yield current;
  }
}

/// Returns signs that the tools called in [tree], their arguments, or the
/// text of their results don't follow the conventions that reports on tool
/// calls rely on (see `sources/antigravity/runtime.dart`).
Iterable<TranscriptWarning> _checkToolConventions(ConversationTree tree) sync* {
  var commands = 0;
  var commandsWithExitCode = 0;
  var tasks = 0;
  var tasksWithResult = 0;

  for (final transcript in tree.transcripts) {
    final id = transcript.conversationId;
    final taskResults = backgroundTaskResults(transcript.steps);
    // The last model call's tools may still be running.
    final lastModelCall = transcript.steps
        .where((step) => step.type == StepType.plannerResponse)
        .lastOrNull;
    final pairs = pairToolCalls(transcript.steps).toList();
    // Results are matched to calls by position, so when a model call is
    // missing a result, its other results may belong to different calls.
    final modelCallsMissingResults = Set<TranscriptStep>.identity()
      ..addAll([
        for (final pair in pairs)
          if (pair.answer == null) pair.modelCall,
      ]);
    final unrecognizedCommandTools = <String>{};
    final unrecognizedRunningTools = <String>{};
    for (final pair in pairs) {
      final answer = pair.answer;
      if (answer == null || !answer.isToolResult || answer.error != null) {
        continue;
      }
      final tool = pair.toolName ?? unknownToolName;
      // The final result of the call, if it has one yet.
      final String? result;
      if (backgroundTaskId(answer.content) case final taskId?) {
        tasks++;
        result = taskResults[taskId]?.result;
        if (result != null) tasksWithResult++;
      } else if (_finishedStatuses.contains(answer.status)) {
        result = answer.content;
      } else {
        if (!_endedEarlyStatuses.contains(answer.status) &&
            !identical(pair.modelCall, lastModelCall)) {
          unrecognizedRunningTools.add(tool);
        }
        result = null;
      }
      if (result == null) continue;

      final arguments = pair.arguments;
      if (stringArgument(arguments, commandArguments) != null) {
        commands++;
        if (answer.exitCode != null || reportedExitCode(result) != null) {
          commandsWithExitCode++;
        }
      } else if (_startsWithExitCode(result) &&
          !modelCallsMissingResults.contains(pair.modelCall)) {
        unrecognizedCommandTools.add(tool);
      }
    }
    for (final tool in unrecognizedCommandTools) {
      yield TranscriptWarning(
        id,
        '$tool results report an exit code, but its calls have no recognized '
        'command argument.',
      );
    }
    for (final tool in unrecognizedRunningTools) {
      yield TranscriptWarning(
        id,
        "A $tool result is still running, but isn't a recognized background "
        'task.',
      );
    }

    final unknownEditingTools = <String>{};
    final editingToolsWithoutPath = <String>{};
    for (final call in summarizeTrajectory(transcript).toolCalls) {
      if (fileEditingTools.contains(call.toolName)) {
        if (call.path == null && call.outcome != ToolCallOutcome.failed) {
          editingToolsWithoutPath.add(call.toolName);
        }
      } else if (call.path != null &&
          _editingToolNamePattern.hasMatch(call.toolName)) {
        unknownEditingTools.add(call.toolName);
      }
    }
    for (final tool in unknownEditingTools) {
      yield TranscriptWarning(
        id,
        "$tool looks like a file-editing tool, but isn't a known one.",
      );
    }
    for (final tool in editingToolsWithoutPath) {
      yield TranscriptWarning(
        id,
        'A $tool call has no recognizable path argument.',
      );
    }
    yield* _checkPathArguments(transcript);
  }

  final rootId = tree.root.conversationId;
  if (commands >= _minimumSample && commandsWithExitCode == 0) {
    yield TranscriptWarning(
      rootId,
      'None of the ${_count(commands, 'command')} that finished in the '
      'conversation or its subagents reported an exit code.',
    );
  }
  if (tasks >= _minimumSample && tasksWithResult == 0) {
    yield TranscriptWarning(
      rootId,
      'None of the ${_count(tasks, 'background task')} in the conversation or '
      'its subagents reported a result.',
    );
  }
}

/// Returns a warning for each tool argument in [transcript] that was taken to
/// be a path because its value looks like one, though it isn't one of the
/// known [pathArguments].
Iterable<TranscriptWarning> _checkPathArguments(
  ConversationTranscript transcript,
) sync* {
  final inferred = <(String tool, String argument)>{};
  for (final pair in pairToolCalls(transcript.steps)) {
    if (pathArgument(pair.arguments) case (:final name, path: _)
        when !pathArguments.contains(name)) {
      inferred.add((pair.toolName ?? unknownToolName, name));
    }
  }
  for (final (tool, argument) in inferred) {
    yield TranscriptWarning(
      transcript.conversationId,
      "The $argument argument of $tool looks like a path, but isn't a known "
      'path argument.',
    );
  }
}

/// The fewest commands or background tasks for which finding none that
/// follow a convention is reported.
///
/// A command that timed out doesn't report an exit code, and a task that's
/// still running hasn't reported a result, so one or two that don't follow
/// a convention aren't a sign that it changed.
const _minimumSample = 3;

/// The statuses of results that are complete. Results that don't record a
/// status are taken to be complete.
const _finishedStatuses = {StepStatus.done, StepStatus.unrecorded};

/// The statuses of results of calls that ended without completing.
const _endedEarlyStatuses = {
  StepStatus.error,
  StepStatus.canceled,
  StepStatus.interrupted,
};

/// Whether [result] reports an exit code on its first line after its
/// timestamps, the way the result of a command does.
///
/// Other tools' results can quote a command's result further down, for
/// example when they show the output of a background task.
bool _startsWithExitCode(String result) {
  final body = result.replaceAll(timestampLinePattern, '').trimLeft();
  final firstLine = LineSplitter.split(body).firstOrNull ?? '';
  return reportedExitCode(firstLine) != null;
}

/// Matches the name of a tool that, going by its name, changes files.
final _editingToolNamePattern = RegExp(
  '(?:^|_)(?:write|edit|replace|create|patch|delete|remove|rename|move|save|'
  r'update|modify|append|insert)(?:_|$)',
);
