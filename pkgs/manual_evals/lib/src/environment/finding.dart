// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// How a fact about the environment that a conversation ran in was learned.
enum Evidence {
  /// The agent's runtime reported it for the conversation.
  reportedByAgentRuntime,

  /// It was observed on this machine now, so it may have changed since the
  /// conversation ran.
  observedNow,
}

/// What is known about one part of the environment that a conversation ran
/// in.
///
/// A part that can't be learned reliably is [Unknown], not guessed or left
/// out, so that a report shows what it doesn't know.
sealed class Finding<T> {}

/// A part of an environment that is known.
final class const Known<T>(
  /// What is known.
  final T value,

  /// How [value] was learned.
  final Evidence evidence,
) implements Finding<T>;

/// A part of an environment that couldn't be learned.
final class const Unknown(
  /// Why it couldn't be learned, as a phrase to show after "unknown", such
  /// as "`flutter --version` exited with code 1".
  final String reason,
) implements Finding<Never>;
