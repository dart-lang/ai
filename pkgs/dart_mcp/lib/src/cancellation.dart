// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'shared.dart';

/// Cancels the one request it is passed to.
///
/// A token belongs to the first request it is passed to, and passing it to a
/// second request throws a [StateError]. Once that request finishes the token
/// is disposed, and [cancel] does nothing.
final class CancellationToken {
  bool _isCancelled = false;
  String? _reason;
  bool _isClaimed = false;
  bool _isDisposed = false;
  void Function()? _abortInFlight;
  Completer<Never>? _whenCancelled;

  /// Whether [cancel] ran before the request finished.
  bool get isCancelled => _isCancelled;

  /// The reason passed to [cancel], if any.
  String? get reason => _reason;

  /// Cancels the request with an optional [reason] for the peer.
  ///
  /// The request fails with a [RequestCancelledException]. Calling this again,
  /// or after the request finished, does nothing.
  void cancel([String? reason]) {
    if (_isCancelled || _isDisposed) return;
    _isCancelled = true;
    _reason = reason;
    _abortInFlight?.call();
    _whenCancelled?.completeError(RequestCancelledException(reason));
  }

  void _throwIfCancelled() {
    if (_isCancelled) throw RequestCancelledException(_reason);
  }
}

/// Thrown by a request whose [CancellationToken] was cancelled.
final class RequestCancelledException implements Exception {
  /// The reason passed to [CancellationToken.cancel], if any.
  final String? reason;

  RequestCancelledException([this.reason]);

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

  final cancelled = token._whenCancelled = Completer<Never>();
  try {
    return await Future.any([request(), cancelled.future]);
  } finally {
    token
      .._whenCancelled = null
      .._abortInFlight = null
      .._isDisposed = true;
  }
}
