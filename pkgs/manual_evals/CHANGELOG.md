## 0.1.0-wip

- Initial experimental structure for `manual_evals`.
- Require Dart `^3.13.0`.
- Add APIs for loading agent conversation transcripts and their subagents'
  transcripts: `loadTranscript`, `loadConversationTree`,
  `resolveConversationId`, `pairToolResults`, and the `TranscriptSource`
  extension point, implemented by `AntigravityTranscriptSource`.
- Report signs of unrecognized transcript formats as `TranscriptWarning`s, and
  add `checkTranscriptFormat` and `tool/check_transcript_format.dart` to check
  real transcripts for them.
- Add the `manual-evals-token-usage` skill, which reports the recorded token
  usage of a conversation and its subagents, and the `measureTokenUsage`,
  `formatTokenReport`, and `runConversationCommand` APIs behind it.
- Add the `manual-evals-trajectory` skill, which summarizes what a
  conversation and its subagents did, turn by turn, and the
  `summarizeTrajectory` and `formatTrajectoryReport` APIs behind it.
- `checkTranscriptFormat` also reports signs that tools, their arguments, or
  the text of their results have been renamed, which reports on tool calls
  rely on.
- Add `pairToolCalls` and `PairedToolCall`, which match each tool call to its
  result, to the error message for a call that couldn't be run, or to nothing
  if the call wasn't answered.
- Add `TranscriptStep.userRequest` and `TranscriptStep.triggeredItems`, which
  read a user input's request and the items it explicitly triggered, and
  `StepStatus.unrecorded`.
- Add `analyzeCode` and `parseAnalyzerOutput`, which run the Dart analyzer on a
  directory and read the problems it reports. This is groundwork for a code
  quality skill.
- Add `CodeAnalysis.grade`, which grades analyzed code from A+ to F, and
  `CodeAnalysis.countsByCode` and `countsByPath`, which count its diagnostics
  by code and by file.
- Add `formatCodeQualityReport`, which reports the grade of analyzed code and
  the problems in it as Markdown.
- `analyzeCode` now fails when its directory doesn't exist or has no Dart
  files, instead of reporting that the code has no problems.
- Add the `manual-evals-code-quality` skill, which grades the Dart code in a
  directory and reports the problems in it, and `runCodeAnalysisCommand`,
  which runs a command-line tool that reports on the code in a directory.
- Fix the trajectory and token usage reports: a turn now has the same number
  in both, the trajectory report says "Last message" for text the model may
  have written before calling tools (`TurnSummary.reply` is now
  `lastMessage`), and it says that canceled calls "didn't finish".
- Add `currentDartSdk` and `detectFlutterSdk`, which find the Dart and Flutter
  SDKs in use, and `Finding`, which is what is known about a part of the
  environment a conversation ran in, or why it's unknown.
- Add `ConversationIdentity`, which says when and how a conversation was
  started.
- Add `EnvironmentSource`, which loads the `AgentEnvironment` that a
  conversation ran in, and `AntigravityEnvironmentSource`, which asks the
  Antigravity runtime for it.
- `AgentEnvironment` now has the tools that a conversation's agent was given,
  and which kinds of the user's customizations it inherits.
- Add `formatEnvironmentReport`, which reports the environment that a
  conversation ran in as Markdown.
- Add the `manual-evals-inspect-environment` skill, which reports the
  environment that a conversation ran in, and `runEnvironmentCommand`, which
  runs a command-line tool that reports on one.
- `runEnvironmentCommand`, and so the `manual-evals-inspect-environment`
  skill's script, now fails when nothing is known about the conversation,
  instead of reporting that every part of its environment is unknown.
- `AgentEnvironment.inheritsUserCustomizations` is now
  `inheritedCustomizations`, and says for each kind of customization which
  scopes (`CustomizationScope`) an agent picks it up from: the user's, the
  workspace's, or the organization's. Before, an agent that left out only the
  user's was reported as isolated.
