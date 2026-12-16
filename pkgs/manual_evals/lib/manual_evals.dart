// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// Support for skills that evaluate AI agents, such as loading agent
/// conversation transcripts.
library;

export 'src/check.dart' show checkTranscriptFormat;
export 'src/code_analysis.dart'
    show
        CodeAnalysis,
        CodeAnalysisException,
        CodeGrade,
        Diagnostic,
        DiagnosticSeverity,
        analyzeCode,
        parseAnalyzerOutput;
export 'src/code_quality_report.dart' show formatCodeQualityReport;
export 'src/command.dart'
    show runCodeAnalysisCommand, runConversationCommand, runEnvironmentCommand;
export 'src/environment/environment.dart'
    show
        AgentEnvironment,
        ConversationIdentity,
        CustomizationKind,
        CustomizationScope,
        EnvironmentSource;
export 'src/environment/finding.dart' show Evidence, Finding, Known, Unknown;
export 'src/environment/report.dart' show formatEnvironmentReport;
export 'src/environment/sdks.dart'
    show DartSdk, FlutterSdk, currentDartSdk, detectFlutterSdk;
export 'src/loading.dart'
    show
        defaultTranscriptSources,
        loadConversationTree,
        loadTranscript,
        resolveConversationId;
export 'src/process.dart' show ProcessRunner;
export 'src/sources/antigravity/environments.dart'
    show AntigravityEnvironmentSource;
export 'src/sources/antigravity/transcripts.dart'
    show AntigravityTranscriptSource;
export 'src/token_report.dart' show formatTokenReport;
export 'src/token_usage.dart'
    show
        ConversationUsage,
        TokenCounts,
        ToolUsage,
        TurnUsage,
        measureTokenUsage;
export 'src/trajectory.dart'
    show
        ToolCallOutcome,
        ToolCallSummary,
        Trajectory,
        TurnSummary,
        summarizeTrajectory;
export 'src/trajectory_report.dart' show formatTrajectoryReport;
export 'src/transcript.dart'
    show
        ConversationTranscript,
        ConversationTree,
        PairedToolCall,
        StepSource,
        StepStatus,
        StepType,
        ToolResult,
        TranscriptNotFoundException,
        TranscriptSource,
        TranscriptStep,
        TranscriptWarning,
        TriggeredItem,
        pairToolCalls,
        pairToolResults;

/// Placeholder function for manual evaluations.
void runManualEval(List<String> args) {
  print('Running manual eval with args: $args');
}
