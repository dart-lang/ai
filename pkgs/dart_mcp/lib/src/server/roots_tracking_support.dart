// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'server.dart';

/// Mix this in to any MCPServer to add support tracking the [Root]s as given
/// by the client in an opinionated way.
///
/// Listens to change events and updates the set of [roots].
///
/// Deprecated along with the roots feature in 2026-07-28, which asks servers
/// to take directories or files through tool parameters, resource URIs or
/// server configuration instead. See
/// https://github.com/modelcontextprotocol/modelcontextprotocol/pull/2577.
@Deprecated(
  'Roots are deprecated as of 2026-07-28, see '
  'https://github.com/modelcontextprotocol/modelcontextprotocol/pull/2577',
)
base mixin RootsTrackingSupport on LoggingSupport {
  /// All known workspace [Root]s from the last roots request.
  ///
  /// May be a [Future] if we are currently requesting the roots.
  FutureOr<List<Root>> get roots => switch (_rootsState) {
    _RootsState.upToDate => _roots!,
    _RootsState.pending => _rootsCompleter!.future,
  };

  /// The current state of [roots], whether it is up to date or waiting on
  /// updated values.
  _RootsState _rootsState = _RootsState.pending;

  /// The list of [roots] if [_rootsState] is [_RootsState.upToDate],
  /// otherwise `null`.
  List<Root>? _roots;

  /// Completer for any pending roots request if [_rootsState] is
  /// [_RootsState.pending], otherwise `null`.
  Completer<List<Root>>? _rootsCompleter = Completer();

  /// Whether or not the connected client supports reporting changes to the
  /// list of roots.
  ///
  /// Only safe to call after calling [initialize] on `super` since this
  /// is based on the client capabilities.
  ///
  /// Always `false` on 2026-07-28 and later, which removed
  /// `notifications/roots/list_changed`. See
  /// https://modelcontextprotocol.io/specification/2026-07-28/changelog#major-changes.
  bool get supportsRootsChanged =>
      clientCapabilities.roots?.listChanged == true &&
      protocolVersion.methodIsValid(RootsListChangedNotification.methodName);

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) {
    initialized.then((_) async {
      if (supportsRootsChanged) {
        rootsListChanged!.listen((event) {
          updateRoots();
        });
      } else if (!supportsRoots &&
          protocolVersion.methodIsValid(ListRootsRequest.methodName)) {
        log(
          LoggingLevel.warning,
          'Client does not support the roots capability, some functionality '
          'may be disabled.',
        );
      }
      await updateRoots();
    });
    return super.initialize(initialization);
  }

  /// Updates the list of [roots] by requesting them from the client.
  ///
  /// Normalizes file paths to file: URIs to handle clients which do not
  /// follow the spec exactly.
  ///
  /// If the current [_rootsCompleter] was not yet completed, then we wait to
  /// complete it until we get an updated list of roots, so that we don't get
  /// stale results from roots requests that are still in flight during a
  /// change notification.
  ///
  /// Resolves [roots] to an empty list without asking the client when it did
  /// not declare the roots capability, or on 2026-07-28 and later, where
  /// `roots/list` is only sent as an input request inside an
  /// `InputRequiredResult`. See
  /// https://modelcontextprotocol.io/specification/2026-07-28/client/roots#listing-roots.
  @mustCallSuper
  Future<void> updateRoots() async {
    _rootsState = _RootsState.pending;
    final previousCompleter = _rootsCompleter;

    // Always create a new completer so we can handle race conditions by
    // checking completer identity.
    final newCompleter = _rootsCompleter = Completer();
    _roots = null;

    if (previousCompleter != null) {
      // Complete previously scheduled completers with our completers value.
      previousCompleter.complete(newCompleter.future);
    }

    ListRootsResult? result;
    try {
      if (supportsRoots &&
          protocolVersion.methodIsValid(ListRootsRequest.methodName)) {
        result = await sendRequest<ListRootsResult>(
          ListRootsRequest.methodName,
          ListRootsRequest(),
        );
      }
    } on RpcException catch (e) {
      log(LoggingLevel.error, 'Error requesting roots: $e');
      // json_rpc_2 completes requests which are still pending when the
      // connection closes with a `StateError`, for instance when a
      // request-scoped exchange is torn down mid-request.
      // ignore: avoid_catching_errors
    } on StateError catch (e) {
      log(LoggingLevel.error, 'Error requesting roots: $e');
    } finally {
      // Only complete the completer if it's still the one we created. Otherwise
      // we wait for the next result to come back and throw away this result.
      if (_rootsCompleter == newCompleter) {
        final roots =
            (result == null ? <Root>[] : result.roots)
                .map<Root?>((root) {
                  // Some clients just give file paths, but the spec states they
                  // should be file: URIs. This converts paths to file: URIs to
                  // paper over that issue.
                  final parsedUri = Uri.tryParse(root.uri);
                  if (parsedUri == null) {
                    log(
                      LoggingLevel.warning,
                      'Invalid root given from client ${root.uri}',
                    );
                    return null;
                  }
                  // No scheme or the scheme actually looks like a windows drive
                  // letter, convert it to a file: URI.
                  if (!parsedUri.hasScheme || parsedUri.scheme.length == 1) {
                    return Root(
                      uri: Uri.file(root.uri).toString(),
                      name: root.name,
                    );
                  }
                  return root;
                })
                // `.nonNulls` gives us a type of Object here due to the
                // extension types, so we use `whereType` instead
                .whereType<Root>()
                .toList();
        newCompleter.complete(roots);
        _roots = roots;
        _rootsCompleter = null;
        _rootsState = _RootsState.upToDate;
      }
    }
  }
}

/// The current state of the roots information.
enum _RootsState {
  /// No change notification since our last update.
  upToDate,

  /// Waiting for a roots response.
  pending,
}
