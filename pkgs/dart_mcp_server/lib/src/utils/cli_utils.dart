// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:io' as io;

import 'package:collection/collection.dart';
import 'package:dart_mcp/server.dart';
import 'package:file/file.dart';
import 'package:meta/meta.dart';
import 'package:process/process.dart';
import 'package:yaml/yaml.dart';

import 'analytics.dart';
import 'names.dart';
import 'sdk.dart';

/// The supported kinds of projects.
enum ProjectKind {
  /// A Flutter project
  flutter,

  /// A Dart project
  dart,

  /// An unknown project, this usually means there was no pubspec.yaml.
  unknown,
}

/// Infers the [ProjectKind] of a given project at [rootUri].
///
/// Currently, this is done by checking for the existence of a `pubspec.yaml`
/// file and whether it contains a Flutter SDK dependency.
Future<ProjectKind> inferProjectKind(
  String rootUri,
  FileSystem fileSystem,
) async {
  final pubspecFile = fileSystem
      .directory(Uri.parse(rootUri))
      .childFile('pubspec.yaml');
  if (!await pubspecFile.exists()) {
    return ProjectKind.unknown;
  }
  final pubspec = loadYaml(await pubspecFile.readAsString()) as Pubspec;

  if (pubspec.flutter != null ||
      pubspec.environment?.containsKey('flutter') == true ||
      pubspec.dependencies
          .followedBy(pubspec.devDependencies)
          .any((dep) => dep.sdk == 'flutter')) {
    return ProjectKind.flutter;
  }
  return ProjectKind.dart;
}

/// Runs [commandForRoot] in each of the project roots specified in the
/// [request], with [arguments].
///
/// These [commandForRoot] plus [arguments] are passed directly to
/// [ProcessManager.run].
///
/// The [commandDescription] is used in the output to describe the command
/// being run. For example, if the command is `['dart', 'fix', '--apply']`, the
/// command description might be `dart fix`.
///
/// The [knownRoots] are used by default if no roots are provided as an
/// argument on the [request]. Otherwise, all roots provided in the request
/// arguments must still be encapsulated by the [knownRoots].
///
/// [defaultPaths] may be specified if one or more path arguments are required
/// for the command (e.g. `dart format <default paths>`). The paths can be
/// absolute or relative paths that point to the directories on which the
/// command should be run. For example, the `dart format` command may pass a
/// default path of '.', which indicates that every Dart file in the working
/// directory should be formatted. The value of `defaultPaths` will only be used
/// if the [request]'s root configuration does not contain a set value for a
/// root's 'paths'.
Future<CallToolResult> runCommandInRoots(
  CallToolRequest request, {
  FutureOr<String> Function(String, FileSystem, Sdk) commandForRoot =
      defaultCommandForRoot,
  List<String> arguments = const [],
  required String commandDescription,
  required FileSystem fileSystem,
  required ProcessManager processManager,
  required List<Root> knownRoots,
  List<String> defaultPaths = const <String>[],
  required Sdk sdk,
  bool rootsFallbackEnabled = true,
}) async {
  final resolved = resolveRootConfigs(
    request,
    knownRoots: knownRoots,
    rootsFallbackEnabled: rootsFallbackEnabled,
  );
  if (resolved.errorResult case final error?) return error;
  final rootConfigs = resolved.rootConfigs!;

  final outputs = <Content>[];
  var isError = false;
  CallToolFailureReason? failureReason;
  for (var rootConfig in rootConfigs) {
    final result = await runCommandInRoot(
      request,
      rootConfig: rootConfig,
      commandForRoot: commandForRoot,
      arguments: arguments,
      commandDescription: commandDescription,
      fileSystem: fileSystem,
      processManager: processManager,
      knownRoots: knownRoots,
      defaultPaths: defaultPaths,
      sdk: sdk,
      rootsFallbackEnabled: rootsFallbackEnabled,
    );
    isError = isError || result.isError == true;
    failureReason ??= result.failureReason;
    outputs.addAll(result.content);
  }
  return CallToolResult(content: outputs, isError: isError)
    ..failureReason = failureReason;
}

/// Runs [commandForRoot] in a single project root specified in the
/// [request], with [arguments].
///
/// If [rootConfig] is passed, this will be used to read the root configuration,
/// otherwise it is read directly off of `request.arguments`.
///
/// These [commandForRoot] plus [arguments] are passed directly to
/// [ProcessManager.run].
///
/// The [commandDescription] is used in the output to describe the command
/// being run. For example, if the command is `['dart', 'fix', '--apply']`, the
/// command description might be `dart fix`.
///
/// [defaultPaths] may be specified if one or more path arguments are required
/// for the command (e.g. `dart format <default paths>`). The paths can be
/// absolute or relative paths that point to the directories on which the
/// command should be run. For example, the `dart format` command may pass a
/// default path of '.', which indicates that every Dart file in the working
/// directory should be formatted. The value of `defaultPaths` will only be used
/// if the [request]'s root configuration does not contain a set value for a
/// root's 'paths'.
Future<CallToolResult> runCommandInRoot(
  CallToolRequest request, {
  Map<String, Object?>? rootConfig,
  FutureOr<String> Function(String, FileSystem, Sdk) commandForRoot =
      defaultCommandForRoot,
  List<String> arguments = const [],
  required String commandDescription,
  required FileSystem fileSystem,
  required ProcessManager processManager,
  required List<Root> knownRoots,
  List<String> defaultPaths = const <String>[],
  required Sdk sdk,
  bool rootsFallbackEnabled = true,
  bool allowMissing = false,
}) async {
  rootConfig ??= request.arguments;
  final validated = validateRootConfig(
    rootConfig,
    defaultPaths: defaultPaths,
    fileSystem: fileSystem,
    knownRoots: knownRoots,
    rootsFallbackEnabled: rootsFallbackEnabled,
    allowMissing: allowMissing,
  );
  if (validated.errorResult case final error?) return error;

  final rootUriString = rootConfig![ParameterNames.root] as String;
  final projectRoot = fileSystem.directory(Uri.parse(rootUriString));
  final commandWithPaths = <String>[
    await commandForRoot(rootUriString, fileSystem, sdk),
    ...arguments,
    ...?validated.paths,
  ];

  final workingDir = fileSystem.directory(projectRoot.path);
  await workingDir.create(recursive: true);

  final result = await processManager.run(
    commandWithPaths,
    workingDirectory: workingDir.path,
    runInShell:
        // Required when running .bat files on windows, but otherwise should
        // be avoided due to escaping behavior.
        io.Platform.isWindows && commandWithPaths.first.endsWith('.bat'),
  );

  final output = (result.stdout as String).trim();
  final errors = (result.stderr as String).trim();
  if (result.exitCode != 0) {
    return CallToolResult(
      content: [
        TextContent(
          text:
              '$commandDescription returned a non-zero exit code in '
              '${projectRoot.path}:\n'
              '$output${errors.isEmpty ? '' : '\nErrors:\n$errors'}',
        ),
        // Returning a non-zero exit code is not considered an "error" in the
        // "isError" sense.
      ],
    );
  }
  return CallToolResult(
    content: [
      TextContent(text: '$commandDescription in ${projectRoot.path}:\n$output'),
    ],
  );
}

/// Resolves the `roots` argument from [request], falling back to [knownRoots]
/// when omitted.
({List<Map<String, Object?>>? rootConfigs, CallToolResult? errorResult})
resolveRootConfigs(
  CallToolRequest request, {
  required List<Root> knownRoots,
  bool rootsFallbackEnabled = true,
}) {
  final rootConfigs = (request.arguments?[ParameterNames.roots] as List?)
      ?.cast<Map<String, Object?>>();
  if (rootConfigs != null && rootConfigs.isEmpty) {
    return (
      rootConfigs: null,
      errorResult: knownRoots.isEmpty
          ? noRootsSetResponse(rootsFallbackEnabled: rootsFallbackEnabled)
          : emptyRootsGivenResponse,
    );
  }
  if (rootConfigs == null) {
    if (knownRoots.isEmpty) {
      return (
        rootConfigs: null,
        errorResult: noRootsSetResponse(
          rootsFallbackEnabled: rootsFallbackEnabled,
        ),
      );
    }
    return (
      rootConfigs: [
        for (final root in knownRoots) {ParameterNames.root: root.uri},
      ],
      errorResult: null,
    );
  }
  return (rootConfigs: rootConfigs, errorResult: null);
}

/// Resolves and validates every `roots` entry from [request] against
/// [knownRoots].
({List<({Root root, List<String>? paths})>? roots, CallToolResult? errorResult})
validateRootConfigs(
  CallToolRequest request, {
  required FileSystem fileSystem,
  required List<Root> knownRoots,
  bool rootsFallbackEnabled = true,
}) {
  final resolved = resolveRootConfigs(
    request,
    knownRoots: knownRoots,
    rootsFallbackEnabled: rootsFallbackEnabled,
  );
  if (resolved.errorResult case final error?) {
    return (roots: null, errorResult: error);
  }
  final validatedRoots = <({Root root, List<String>? paths})>[];
  for (final rootConfig in resolved.rootConfigs!) {
    final validated = validateRootConfig(
      rootConfig,
      fileSystem: fileSystem,
      knownRoots: knownRoots,
      rootsFallbackEnabled: rootsFallbackEnabled,
    );
    if (validated.errorResult case final error?) {
      return (roots: null, errorResult: error);
    }
    validatedRoots.add((root: validated.root!, paths: validated.paths));
  }
  return (roots: validatedRoots, errorResult: null);
}

/// Validates a root argument given via [rootConfig], ensuring that it falls
/// under one of the [knownRoots], and that all `paths` arguments are also under
/// the given root.
///
/// Returns a root on success, equal to the given root as a directory URI with a
/// trailing slash (this could be a subdirectory of one of the [knownRoots]), as
/// well as any paths that were validated. The trailing slash lets callers
/// resolve relative paths against the root with [Uri.resolve].
///
/// If no [ParameterNames.paths] are provided, then the [defaultPaths] will be
/// used, if present. Otherwise no paths are validated or will be returned.
///
/// On failure, returns a [CallToolResult].
({Root? root, List<String>? paths, CallToolResult? errorResult})
validateRootConfig(
  Map<String, Object?>? rootConfig, {
  List<String>? defaultPaths,
  required FileSystem fileSystem,
  required List<Root> knownRoots,
  bool rootsFallbackEnabled = true,
  bool allowMissing = false,
}) {
  final rootUriString = rootConfig?[ParameterNames.root] as String?;
  if (rootUriString == null) {
    // This shouldn't happen based on the schema, but handle defensively.
    return (
      root: null,
      paths: null,
      errorResult: rootErrorResult(
        'Invalid root configuration: missing `root` key.',
        CallToolFailureReason.noRootGiven,
      ),
    );
  }
  final rootUri = Uri.tryParse(rootUriString);
  if (rootUri == null) {
    return (
      root: null,
      paths: null,
      errorResult: invalidFileUriResponse(rootUriString),
    );
  }
  if (rootUri.scheme != 'file') {
    return (
      root: null,
      paths: null,
      errorResult: invalidRootSchemeResponse(rootUriString),
    );
  }
  final rawPath = tryFromFileUri(rootUri, fileSystem);
  if (rawPath == null) {
    return (
      root: null,
      paths: null,
      errorResult: invalidFileUriResponse(rootUriString),
    );
  }

  final knownRoot = knownRoots.firstWhereOrNull(
    (root) => isUnderRoot(root, rootUriString, fileSystem),
  );
  if (knownRoot == null) {
    var pathExists = true;
    if (!allowMissing) {
      try {
        pathExists =
            fileSystem.typeSync(rawPath) != FileSystemEntityType.notFound;
      } on FileSystemException {
        // Assume the path exists if it cannot be inspected.
      }
    }
    return (
      root: null,
      paths: null,
      errorResult: invalidRootPathResponse(
        rootUriString,
        knownRoots,
        rootsFallbackEnabled: rootsFallbackEnabled,
        pathExists: pathExists,
      ),
    );
  }
  final root = Root(uri: fileSystem.directory(rootUri).uri.toString());

  final paths =
      (rootConfig?[ParameterNames.paths] as List?)?.cast<String>() ??
      defaultPaths;
  if (paths != null) {
    final invalidPaths = paths.where(
      (path) => !isUnderRoot(root, path, fileSystem),
    );
    if (invalidPaths.isNotEmpty) {
      return (
        root: null,
        paths: null,
        errorResult: rootErrorResult(
          'Paths are not allowed to escape their project root:\n'
          '${invalidPaths.join('\n')}',
          CallToolFailureReason.invalidPath,
        ),
      );
    }
  }
  return (root: root, paths: paths, errorResult: null);
}

/// Returns 'dart' or 'flutter' based on the pubspec contents.
///
/// Throws an [ArgumentError] if there is no pubspec.
Future<String> defaultCommandForRoot(
  String rootUri,
  FileSystem fileSystem,
  Sdk sdk,
) async => switch (await inferProjectKind(rootUri, fileSystem)) {
  ProjectKind.dart => sdk.dartExecutablePath,
  ProjectKind.flutter => sdk.flutterExecutablePath,
  ProjectKind.unknown => throw ArgumentError.value(
    rootUri,
    'rootUri',
    'Unknown project kind at root $rootUri. All projects must have a '
        'pubspec.',
  ),
};

/// Returns whether [uri] is under or exactly equal to [root].
///
/// Relative URIs will always be under [root] unless they escape it with `../`.
bool isUnderRoot(Root root, String uri, FileSystem fileSystem) {
  // This normalizes the URI to ensure it is treated as a directory (for example
  // ensures it ends with a trailing slash).
  final rootUri = fileSystem.directory(Uri.parse(root.uri)).uri;
  final resolvedUri = rootUri.resolve(uri);
  // We don't care about queries or fragments, but the scheme/authority must
  // match.
  if (rootUri.scheme != resolvedUri.scheme ||
      rootUri.authority != resolvedUri.authority) {
    return false;
  }
  // Canonicalizing the paths handles any `../` segments and also deals with
  // trailing slashes versus no trailing slashes.

  final canonicalRootPath = fileSystem.path.canonicalize(rootUri.path);
  final canonicalUriPath = fileSystem.path.canonicalize(resolvedUri.path);
  return canonicalRootPath == canonicalUriPath ||
      fileSystem.path.isWithin(canonicalRootPath, canonicalUriPath);
}

/// Converts a `file:` [uri] to a path on [fileSystem], or `null` if invalid.
String? tryFromFileUri(Uri uri, FileSystem fileSystem) {
  if (uri.scheme != 'file') return null;
  if (uri.host.isNotEmpty && fileSystem.path.separator != r'\') return null;
  try {
    return fileSystem.path.fromUri(uri);
  } catch (_) {
    return null;
  }
}

/// Walks up from [uriString] to find the nearest ancestor containing
/// `pubspec.yaml` or `.git`, stopping before the user's home directory and
/// filesystem root.
///
/// When [allowMissing] is `true`, walks up past missing path segments first.
/// Returns `null` if no marker is found or [uriString] is invalid.
Future<Root?> discoverRootForUri(
  String uriString,
  FileSystem fileSystem, {
  bool allowMissing = false,
  @visibleForTesting String? homeDirectory,
}) async {
  final uri = Uri.tryParse(uriString);
  final rawPath = uri == null ? null : tryFromFileUri(uri, fileSystem);
  if (rawPath == null ||
      !fileSystem.path.isAbsolute(rawPath) ||
      fileSystem.path.isRootRelative(rawPath)) {
    return null;
  }
  final normalizedPath = fileSystem.path.normalize(rawPath);

  final FileSystemEntityType entityType;
  try {
    entityType = await fileSystem.type(normalizedPath);
  } on FileSystemException {
    return null;
  }

  Directory current;
  if (entityType == FileSystemEntityType.directory) {
    current = fileSystem.directory(normalizedPath);
  } else if (entityType == FileSystemEntityType.file) {
    current = fileSystem.file(normalizedPath).parent;
  } else if (allowMissing && entityType == FileSystemEntityType.notFound) {
    current = fileSystem.directory(normalizedPath);
    try {
      while (!await current.exists() && current.parent.path != current.path) {
        current = current.parent;
      }
      if (!await current.exists()) return null;
    } on FileSystemException {
      return null;
    }
  } else {
    return null;
  }

  final effectiveHome = homeDirectory ?? _defaultHomeDirectory();
  final canonicalHome =
      effectiveHome != null &&
          fileSystem.path.isAbsolute(effectiveHome) &&
          !fileSystem.path.isRootRelative(effectiveHome)
      ? fileSystem.path.canonicalize(effectiveHome)
      : null;

  while (true) {
    final parent = current.parent;
    if (parent.path == current.path) break;
    if (canonicalHome != null &&
        fileSystem.path.canonicalize(current.path) == canonicalHome) {
      break;
    }
    try {
      if (await current.childFile('pubspec.yaml').exists() ||
          await fileSystem.type(fileSystem.path.join(current.path, '.git')) !=
              FileSystemEntityType.notFound) {
        return Root(uri: current.uri.toString());
      }
    } on FileSystemException {
      // Ignore and continue walking up.
    }
    current = parent;
  }
  return null;
}

/// Returns the user's home directory from Windows or POSIX environment
/// variables, or `null` if unset.
String? _defaultHomeDirectory() {
  final env = io.Platform.environment;
  return io.Platform.isWindows
      ? env['USERPROFILE'] ??
            (env['HOMEDRIVE'] != null && env['HOMEPATH'] != null
                ? '${env['HOMEDRIVE']}${env['HOMEPATH']}'
                : null)
      : env['HOME'];
}

/// Creates an error [CallToolResult] with [text] and [reason].
CallToolResult rootErrorResult(String text, CallToolFailureReason reason) =>
    CallToolResult(isError: true, content: [TextContent(text: text)])
      ..failureReason = reason;

String _addRootHint(String uri) =>
    'Call the `${ToolNames.roots.name}` tool with '
    '`${ParameterNames.command}: "add"` and '
    '`${ParameterNames.uris}: ["$uri"]`, then retry.';

/// Error response when no project roots are registered.
CallToolResult noRootsSetResponse({bool rootsFallbackEnabled = true}) =>
    rootErrorResult(
      rootsFallbackEnabled
          ? 'No roots set. ${_addRootHint('file:///path/to/project')}'
          : 'No roots set. The client must register at least one project '
                'root to use this tool.',
      CallToolFailureReason.noRootsSet,
    );

/// Error response when an empty `roots` list is passed.
final emptyRootsGivenResponse = rootErrorResult(
  'A list of roots was provided, but it was empty. Either omit the '
  '`roots` parameter to use the default roots, or provide a '
  'non-empty list of roots.',
  CallToolFailureReason.noRootsSet,
);

/// Error response when a root URI does not use the `file:` scheme.
CallToolResult invalidRootSchemeResponse(String rawRootUri) => rootErrorResult(
  'Only file scheme URIs are allowed for roots (e.g. '
  '`file:///path/to/root`), got `$rawRootUri`.',
  CallToolFailureReason.invalidRootScheme,
);

/// Error response when a `file:` URI cannot be converted to a path.
CallToolResult invalidFileUriResponse(String rawRootUri) => rootErrorResult(
  'Invalid file URI `$rawRootUri`. Expected a valid `file:` URI (e.g. '
  '`file:///path/to/project`).',
  CallToolFailureReason.invalidRootPath,
);

/// Error response when a root URI is not under any of [knownRoots].
CallToolResult invalidRootPathResponse(
  String rootUriString,
  List<Root> knownRoots, {
  bool rootsFallbackEnabled = true,
  required bool pathExists,
}) {
  if (knownRoots.isEmpty) {
    if (!rootsFallbackEnabled) {
      return rootErrorResult(
        'No roots set. The client has not registered any project roots.',
        CallToolFailureReason.noRootsSet,
      );
    }
    return rootErrorResult(
      pathExists
          ? 'No roots set, and no `pubspec.yaml` or `.git` was found above '
                '`$rootUriString`. ${_addRootHint(rootUriString)}'
          : 'No roots set, and path `$rootUriString` does not exist.',
      CallToolFailureReason.noRootsSet,
    );
  }

  final registered = knownRoots.map((r) => '- ${r.uri}').join('\n');
  final hint = !rootsFallbackEnabled
      ? ''
      : pathExists
      ? '\n\nNo `pubspec.yaml` or `.git` was found above this path. '
            '${_addRootHint(rootUriString)}'
      : '\n\nPath `$rootUriString` does not exist.';
  return rootErrorResult(
    'Invalid root $rootUriString, must be under one of the registered project '
    'roots:\n\n$registered$hint',
    CallToolFailureReason.invalidRootPath,
  );
}

/// The schema for the `roots` parameter for any tool that accepts it.
ListSchema rootsSchema({bool supportsPaths = false}) => Schema.list(
  title: 'The project roots to run this tool in.',
  items: Schema.object(
    properties: {
      ParameterNames.root: rootSchema,
      if (supportsPaths)
        ParameterNames.paths: Schema.list(
          title:
              'Paths to run this tool on. Must resolve to a path that is '
              'within the "root".',
          items: Schema.string(),
        ),
    },
    required: [ParameterNames.root],
    additionalProperties: false,
  ),
);

final rootSchema = Schema.string(
  title: 'The file URI of the project root to run this tool in.',
  description:
      'Must be a `file:` URI (e.g. file:///absolute/path/to/root). When the '
      '`${ToolNames.roots.name}` tool is enabled, the nearest `pubspec.yaml` '
      'or `.git` ancestor is registered automatically.',
);

/// Very thin extension type for a pubspec just containing what we need.
///
/// We assume a valid pubspec.
extension type Pubspec(Map<dynamic, dynamic> _value) {
  Iterable<Dependency> get dependencies =>
      (_value['dependencies'] as Map<dynamic, dynamic>?)?.values
          .cast<Dependency>() ??
      [];
  Iterable<Dependency> get devDependencies =>
      (_value['dev_dependencies'] as Map<dynamic, dynamic>?)?.values
          .cast<Dependency>() ??
      [];

  Map<dynamic, dynamic>? get environment =>
      _value['environment'] as Map<dynamic, dynamic>?;

  Map<dynamic, dynamic>? get flutter =>
      _value['flutter'] as Map<dynamic, dynamic>?;
}

/// An entry in `dependencies`, `dev_dependencies`, etc.
///
/// These might be [String] or [Map] types.
extension type Dependency(Object? _value) {
  /// If this is an `sdk` dependency, return that sdk, otherwise `null`.
  String? get sdk => _value is Map ? _value['sdk'] as String? : null;
}
