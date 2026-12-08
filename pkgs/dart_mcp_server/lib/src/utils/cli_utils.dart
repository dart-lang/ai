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
  var rootConfigs = (request.arguments?[ParameterNames.roots] as List?)
      ?.cast<Map<String, Object?>>();

  if (rootConfigs != null && rootConfigs.isEmpty) {
    return knownRoots.isEmpty
        ? noRootsSetResponse(rootsFallbackEnabled: rootsFallbackEnabled)
        : emptyRootsGivenResponse;
  }

  // Default to use the known roots if none were specified.
  if (rootConfigs == null) {
    if (knownRoots.isEmpty) {
      return noRootsSetResponse(rootsFallbackEnabled: rootsFallbackEnabled);
    }
    rootConfigs = [
      for (final root in knownRoots) {ParameterNames.root: root.uri},
    ];
  }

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
}) async {
  rootConfig ??= request.arguments;
  final rootUriString = rootConfig?[ParameterNames.root] as String?;
  if (rootUriString == null) {
    // This shouldn't happen based on the schema, but handle defensively.
    return CallToolResult(
      content: [
        TextContent(text: 'Invalid root configuration: missing `root` key.'),
      ],
      isError: true,
    )..failureReason ??= CallToolFailureReason.noRootGiven;
  }

  final rootUri = Uri.tryParse(rootUriString);
  if (rootUri == null || rootUri.scheme != 'file') {
    return invalidRootSchemeResponse(rootUriString);
  }
  if (tryFromFileUri(rootUri, fileSystem) == null) {
    return invalidFileUriResponse(rootUriString);
  }

  final root = knownRoots.firstWhereOrNull(
    (root) => isUnderRoot(root, rootUriString, fileSystem),
  );
  if (root == null) {
    return invalidRootPathResponse(
      rootUriString,
      knownRoots,
      rootsFallbackEnabled: rootsFallbackEnabled,
    );
  }
  final projectRoot = fileSystem.directory(rootUri);

  final commandWithPaths = <String>[
    await commandForRoot(rootUriString, fileSystem, sdk),
    ...arguments,
  ];
  final paths =
      (rootConfig?[ParameterNames.paths] as List?)?.cast<String>() ??
      defaultPaths;
  final invalidPaths = paths.where(
    (path) => !isUnderRoot(root, path, fileSystem),
  );
  if (invalidPaths.isNotEmpty) {
    return CallToolResult(
      content: [
        TextContent(
          text:
              'Paths are not allowed to escape their project root:\n'
              '${invalidPaths.join('\n')}',
        ),
      ],
      isError: true,
    )..failureReason ??= CallToolFailureReason.invalidPath;
  }
  commandWithPaths.addAll(paths);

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
}) {
  final rootUriString = rootConfig?[ParameterNames.root] as String?;
  if (rootUriString == null) {
    // This shouldn't happen based on the schema, but handle defensively.
    return (
      root: null,
      paths: null,
      errorResult: CallToolResult(
        content: [
          TextContent(text: 'Invalid root configuration: missing `root` key.'),
        ],
        isError: true,
      )..failureReason ??= CallToolFailureReason.noRootGiven,
    );
  }
  final rootUri = Uri.tryParse(rootUriString);
  if (rootUri == null || rootUri.scheme != 'file') {
    return (
      root: null,
      paths: null,
      errorResult: invalidRootSchemeResponse(rootUriString),
    );
  }
  if (tryFromFileUri(rootUri, fileSystem) == null) {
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
    return (
      root: null,
      paths: null,
      errorResult: invalidRootPathResponse(
        rootUriString,
        knownRoots,
        rootsFallbackEnabled: rootsFallbackEnabled,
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
        errorResult: CallToolResult(
          content: [
            TextContent(
              text:
                  'Paths are not allowed to escape their project root:\n'
                  '${invalidPaths.join('\n')}',
            ),
          ],
          isError: true,
        )..failureReason ??= CallToolFailureReason.invalidPath,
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
/// Returns `null` if no marker is found or [uriString] is invalid.
Future<Root?> discoverRootForUri(
  String uriString,
  FileSystem fileSystem, {
  @visibleForTesting String? homeDirectory,
}) async {
  final uri = Uri.tryParse(uriString);
  if (uri == null) return null;

  final rawPath = tryFromFileUri(uri, fileSystem);
  if (rawPath == null) return null;

  final normalizedPath = fileSystem.path.normalize(
    fileSystem.path.absolute(rawPath),
  );
  final FileSystemEntityType entityType;
  try {
    entityType = await fileSystem.type(normalizedPath);
  } on FileSystemException {
    return null;
  }

  Directory current;
  if (entityType == FileSystemEntityType.directory) {
    current = fileSystem.directory(normalizedPath).absolute;
  } else if (entityType == FileSystemEntityType.file) {
    current = fileSystem.file(normalizedPath).parent.absolute;
  } else {
    return null;
  }

  final effectiveHome = homeDirectory ?? _defaultHomeDirectory();
  final canonicalHome =
      effectiveHome != null &&
          effectiveHome.isNotEmpty &&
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
      if (await current.childFile('pubspec.yaml').exists()) {
        return Root(uri: current.uri.toString());
      }
      final gitPath = fileSystem.path.join(current.path, '.git');
      if (await fileSystem.type(gitPath) != FileSystemEntityType.notFound) {
        return Root(uri: current.uri.toString());
      }
    } on FileSystemException {
      return null;
    }
    current = parent;
  }
  return null;
}

String? _defaultHomeDirectory() {
  final env = io.Platform.environment;
  final home = io.Platform.isWindows
      ? env['USERPROFILE'] ??
            (env['HOMEDRIVE'] != null && env['HOMEPATH'] != null
                ? '${env['HOMEDRIVE']}${env['HOMEPATH']}'
                : null)
      : env['HOME'];
  return (home == null || home.isEmpty) ? null : home;
}

/// Error response when no project roots are registered.
CallToolResult noRootsSetResponse({bool rootsFallbackEnabled = true}) =>
    CallToolResult(
      isError: true,
      content: [
        TextContent(
          text: rootsFallbackEnabled
              ? 'No roots set. Call the `${ToolNames.roots.name}` tool with '
                    '`${ParameterNames.command}: "add"` and '
                    '`${ParameterNames.uris}: ["file:///path/to/project"]`, '
                    'then retry.'
              : 'No roots set. The client must register at least one project '
                    'root to use this tool.',
        ),
      ],
    )..failureReason = CallToolFailureReason.noRootsSet;

/// Error response when an empty `roots` list is passed.
final emptyRootsGivenResponse = CallToolResult(
  isError: true,
  content: [
    TextContent(
      text:
          'A list of roots was provided, but it was empty. Either omit the '
          '`roots` parameter to use the default roots, or provide a '
          'non-empty list of roots.',
    ),
  ],
)..failureReason = CallToolFailureReason.noRootsSet;

/// Error response when a root URI does not use the `file:` scheme.
CallToolResult invalidRootSchemeResponse(String rawRootUri) => CallToolResult(
  content: [
    TextContent(
      text:
          'Only file scheme URIs are allowed for roots (e.g. '
          '`file:///path/to/root`), got `$rawRootUri`.',
    ),
  ],
  isError: true,
)..failureReason = CallToolFailureReason.invalidRootScheme;

/// Error response when a `file:` URI cannot be converted to a path.
CallToolResult invalidFileUriResponse(String rawRootUri) => CallToolResult(
  content: [
    TextContent(
      text:
          'Invalid file URI `$rawRootUri`. Expected a valid `file:` URI (e.g. '
          '`file:///path/to/project`).',
    ),
  ],
  isError: true,
)..failureReason = CallToolFailureReason.invalidRootPath;

/// Error response when a root URI is not under any of [knownRoots].
CallToolResult invalidRootPathResponse(
  String rootUriString,
  List<Root> knownRoots, {
  bool rootsFallbackEnabled = true,
}) {
  if (knownRoots.isEmpty) {
    return CallToolResult(
      content: [
        TextContent(
          text: rootsFallbackEnabled
              ? 'No roots set, and no `pubspec.yaml` or `.git` was found above '
                    '`$rootUriString`. Call the `${ToolNames.roots.name}` tool '
                    'with `${ParameterNames.command}: "add"` and '
                    '`${ParameterNames.uris}: ["$rootUriString"]`, then retry.'
              : 'No roots set. The client has not registered any project '
                    'roots.',
        ),
      ],
      isError: true,
    )..failureReason = CallToolFailureReason.noRootsSet;
  }

  final registered = knownRoots.map((r) => '- ${r.uri}').join('\n');
  final buffer = StringBuffer(
    'Invalid root $rootUriString, must be under one of the registered project '
    'roots:\n\n$registered',
  );
  if (rootsFallbackEnabled) {
    buffer.write(
      '\n\nNo `pubspec.yaml` or `.git` was found above this path. Call the '
      '`${ToolNames.roots.name}` tool with `${ParameterNames.command}: "add"` '
      'and `${ParameterNames.uris}: ["$rootUriString"]`, then retry.',
    );
  }
  return CallToolResult(
    content: [TextContent(text: buffer.toString())],
    isError: true,
  )..failureReason = CallToolFailureReason.invalidRootPath;
}

/// The schema for the `roots` parameter for any tool that accepts it.
ListSchema rootsSchema({bool supportsPaths = false, String? rootDescription}) =>
    Schema.list(
      title: 'The project roots to run this tool in.',
      items: Schema.object(
        properties: {
          ParameterNames.root: rootDescription == null
              ? rootSchema
              : Schema.string(
                  title: rootSchema.title,
                  description: rootDescription,
                ),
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
