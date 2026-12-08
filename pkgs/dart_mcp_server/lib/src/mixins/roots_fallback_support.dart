// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:collection';

import 'package:async/async.dart';

import 'package:dart_mcp/server.dart';
import 'package:meta/meta.dart';

import '../features_configuration.dart';
import '../utils/analytics.dart';
import '../utils/cli_utils.dart';
import '../utils/constants.dart';
import '../utils/file_system.dart';
import '../utils/names.dart';

/// Adds a fallback mode for roots when they aren't supported.
///
/// Overrides [listRoots] to return the manually added roots through
/// an MCP tool command.
///
/// Overrides [rootsListChanged] to return a custom stream of events based
/// on the tool calls.
base mixin RootsFallbackSupport on ToolsSupport, RootsTrackingSupport
    implements FileSystemSupport {
  /// Whether the `roots` tool is enabled.
  bool get rootsFallbackEnabled => true;

  /// Set of custom roots
  final Set<Root> _customRoots = HashSet<Root>(
    equals: (a, b) => a.uri == b.uri,
    hashCode: (root) => root.uri.hashCode,
  );

  /// Always supported, either by the client or this mixin.
  @override
  bool get supportsRoots => true;

  @override
  bool get supportsRootsChanged => true;

  /// Combines the client stream and the fallback controller stream.
  @override
  Stream<RootsListChangedNotification?> get rootsListChanged {
    final clientStream = super.rootsListChanged;
    if (clientStream == null) {
      return _rootsListChangedFallbackController.stream;
    }
    return StreamGroup.merge([
      clientStream,
      _rootsListChangedFallbackController.stream,
    ]);
  }

  /// Broadcast controller for roots list changed events from usage of the
  /// roots tool.
  final _rootsListChangedFallbackController =
      StreamController<RootsListChangedNotification?>.broadcast();

  bool _listeningToRootsChanged = false;
  bool _updatingFromFallback = false;
  int _pendingFallbackNotifications = 0;

  @override
  FutureOr<InitializeResult> initialize(InitializeRequest request) async {
    try {
      final result = await super.initialize(request);
      unawaited(initialized.then((_) => _listeningToRootsChanged = true));
      return result;
    } finally {
      registerTool(rootsTool, _roots);
    }
  }

  @override
  Future<void> updateRoots() async {
    if (!_updatingFromFallback && _pendingFallbackNotifications > 0) {
      _pendingFallbackNotifications--;
      return;
    }
    await super.updateRoots();
  }

  /// Notifies [rootsListChanged] listeners and awaits a single [updateRoots]
  /// pass, suppressing the redundant update triggered by our own listener.
  Future<void> _notifyAndUpdateRoots() async {
    if (_listeningToRootsChanged) {
      _pendingFallbackNotifications++;
    }
    _rootsListChangedFallbackController.add(RootsListChangedNotification());
    _updatingFromFallback = true;
    final Future<void> future;
    try {
      future = updateRoots();
    } finally {
      _updatingFromFallback = false;
    }
    await future;
  }

  @visibleForTesting
  static final List<Tool> allTools = [rootsTool];

  @override
  Future<ListRootsResult> listRoots([ListRootsRequest? request]) async {
    final clientRoots = <Root>[];
    if (super.supportsRoots) {
      try {
        final result = await super.listRoots(request);
        clientRoots.addAll(result.roots);
      } catch (e, s) {
        log(LoggingLevel.error, 'Failed to list roots from client: $e\n$s');
      }
    }

    final seenUris = <String>{};
    final allRoots = <Root>[];

    for (final root in clientRoots.followedBy(_customRoots)) {
      if (seenUris.add(root.uri)) {
        allRoots.add(root);
      }
    }

    return ListRootsResult(roots: allRoots);
  }

  /// Handles requests to the roots tool, delegating to the subcommand.
  Future<CallToolResult> _roots(CallToolRequest request) async {
    final command = request.arguments![ParameterNames.command] as String;
    switch (command) {
      case RootsCommands.add:
        return _addRoots(request);
      case RootsCommands.remove:
        return _removeRoots(request);
      default:
        return CallToolResult(
          isError: true,
          content: [TextContent(text: 'Unknown command: $command')],
        )..failureReason = CallToolFailureReason.noSuchCommand;
    }
  }

  Future<CallToolResult> _addRoots(CallToolRequest request) async {
    final uris = (request.arguments?[ParameterNames.uris] as List)
        .cast<String>();
    final rootsToAdd = <Root>[];
    for (final rawUri in uris) {
      final normalized = _normalizeRootUri(rawUri);
      if (normalized.error case final error?) {
        return error;
      }
      rootsToAdd.add(Root(uri: normalized.uri!));
    }
    _customRoots.addAll(rootsToAdd);
    await _notifyAndUpdateRoots();
    return success;
  }

  Future<CallToolResult> _removeRoots(CallToolRequest request) async {
    final uris = (request.arguments?[ParameterNames.uris] as List)
        .cast<String>();
    final pathsToRemove = <String>{};
    final rawToRemove = <String>{...uris};
    for (final rawUri in uris) {
      final normalized = _normalizeRootUri(rawUri);
      if (normalized.error case final error?) {
        return error;
      }
      final uriString = normalized.uri!;
      rawToRemove.add(uriString);
      pathsToRemove.add(
        fileSystem.path.canonicalize(
          fileSystem.path.fromUri(Uri.parse(uriString)),
        ),
      );
    }
    _customRoots.removeWhere((root) {
      if (rawToRemove.contains(root.uri)) return true;
      final parsed = Uri.tryParse(root.uri);
      if (parsed == null || parsed.scheme != 'file') return false;
      try {
        final canonical = fileSystem.path.canonicalize(
          fileSystem.path.fromUri(parsed),
        );
        return pathsToRemove.contains(canonical);
      } catch (_) {
        return false;
      }
    });
    await _notifyAndUpdateRoots();
    return success;
  }

  /// Validates [rawUri] as an absolute `file:` URI, converting absolute paths.
  ({String? uri, CallToolResult? error}) _normalizeRootUri(String rawUri) {
    final parsed = Uri.tryParse(rawUri);
    if (parsed == null) {
      return (
        uri: null,
        error: CallToolResult(
          isError: true,
          content: [
            TextContent(
              text:
                  'Invalid root URI `$rawUri`. Expected a `file:` URI (e.g. '
                  '`file:///path/to/project`).',
            ),
          ],
        )..failureReason = CallToolFailureReason.invalidRootPath,
      );
    }
    if (!parsed.hasScheme || parsed.scheme.length == 1) {
      if (!fileSystem.path.isAbsolute(rawUri) ||
          fileSystem.path.isRootRelative(rawUri)) {
        return (
          uri: null,
          error: CallToolResult(
            isError: true,
            content: [
              TextContent(
                text:
                    'Root `$rawUri` must be an absolute `file:` URI (e.g. '
                    '`file:///path/to/project`), not a relative path.',
              ),
            ],
          )..failureReason = CallToolFailureReason.invalidRootPath,
        );
      }
      return (
        uri: fileSystem
            .directory(fileSystem.path.normalize(rawUri))
            .uri
            .toString(),
        error: null,
      );
    }
    if (parsed.scheme != 'file') {
      return (uri: null, error: invalidRootSchemeResponse(rawUri));
    }
    final rawPath = tryFromFileUri(parsed, fileSystem);
    if (rawPath == null) {
      return (uri: null, error: invalidFileUriResponse(rawUri));
    }
    return (
      uri: fileSystem
          .directory(fileSystem.path.normalize(rawPath))
          .uri
          .toString(),
      error: null,
    );
  }

  @override
  Future<void> shutdown() async {
    await super.shutdown();
    await _rootsListChangedFallbackController.close();
  }

  static final rootsTool = Tool(
    name: ToolNames.roots.name,
    description: 'Manage project roots.',
    inputSchema: Schema.object(
      properties: {
        ParameterNames.command: EnumSchema.untitledSingleSelect(
          description: 'The command to execute.',
          values: [RootsCommands.add, RootsCommands.remove],
        ),
        ParameterNames.uris: Schema.list(
          description:
              'The `file:` URIs to add or remove (e.g. '
              '`file:///path/to/project`).',
          items: Schema.string(),
        ),
      },
      required: [ParameterNames.command, ParameterNames.uris],
      additionalProperties: false,
    ),
  )..categories = [FeatureCategory.all];
}

extension RootsCommands on Never {
  static const add = 'add';
  static const remove = 'remove';
}
