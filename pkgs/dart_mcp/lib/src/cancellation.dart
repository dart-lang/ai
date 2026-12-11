// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'shared.dart';

/// Lets you cancel a request that you pair it with.
///
/// Pair a token with a request by passing it alongside that request, then call
/// [cancel] to stop waiting on it and let the peer know it can stop working.
/// A token can only be paired with one request, and pairing it with another
/// throws a [StateError]. Once the request finishes, [cancel] does nothing.
final class CancellationToken {
  bool _isCancelled = false;
  String? _reason;
  bool _isClaimed = false;
  bool _isDisposed = false;
  void Function()? _abortInFlight;
  void Function()? _onCancel;

  /// Whether [cancel] ran before the request finished.
  bool get isCancelled => _isCancelled;

  /// The reason passed to [cancel], if any.
  String? get reason => _reason;

  /// Cancels the request with an optional [reason] for the peer.
  ///
  /// The request fails with a [RequestCancelledException]. Calling this again,
  /// or after the request finished, does nothing.
  void cancel({String? reason}) {
    if (_isCancelled || _isDisposed) return;
    _isCancelled = true;
    _reason = reason;
    _abortInFlight?.call();
    _onCancel?.call();
  }

  void _throwIfCancelled() {
    if (_isCancelled) throw RequestCancelledException(reason: _reason);
  }
}

/// Thrown by a request whose [CancellationToken] was cancelled.
final class RequestCancelledException implements Exception {
  /// The reason passed to [CancellationToken.cancel], if any.
  final String? reason;

  RequestCancelledException({this.reason});

  @override
  String toString() =>
      'RequestCancelledException${reason == null ? '' : ': $reason'}';
}

Future<T> runWithCancellation<T>(
  CancellationToken? token,
  Future<T> Function() request,
) async {
  if (token == null) return request();
  if (token._isClaimed) {
    throw StateError('A CancellationToken can only be used for one request.');
  }
  token._isClaimed = true;
  token._throwIfCancelled();

  final result = Completer<T>();
  token._onCancel = () {
    if (!result.isCompleted) {
      result.completeError(RequestCancelledException(reason: token.reason));
    }
  };
  unawaited(
    Future.sync(request).then(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!result.isCompleted) result.completeError(error, stackTrace);
      },
    ),
  );
  try {
    return await result.future;
  } finally {
    token
      .._onCancel = null
      .._abortInFlight = null
      .._isDisposed = true;
  }
}
