// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import '../process.dart';
import 'finding.dart';

/// A Dart SDK.
final class const DartSdk({
  /// The SDK's version, such as `3.13.4`.
  required final String version,

  /// The path of the program that runs Dart code with the SDK, normally its
  /// `dart`.
  required final String executable,
});

/// The Dart SDK that is running this program.
///
/// A script that an agent runs with `dart run` is run by the `dart` on the
/// agent's path, so this is also the SDK that the agent's `dart` commands
/// use.
///
/// For a program that has been compiled to an executable, this is the SDK it
/// was compiled with, and [DartSdk.executable] is the program itself.
Known<DartSdk> currentDartSdk() => Known(
  DartSdk(
    // The version is followed by details, as in `3.13.4 (stable) (...)`.
    version: Platform.version.split(' ').first,
    executable: Platform.resolvedExecutable,
  ),
  Evidence.observedNow,
);

/// A Flutter SDK.
final class const FlutterSdk({
  /// The version of the Flutter framework, such as `3.41.0`.
  required final String version,

  /// The release channel the SDK is on, such as `stable`, if it reports one.
  final String? channel,

  /// The Git revision of the framework, if the SDK reports one.
  final String? revision,

  /// The version of the Dart SDK that comes with the SDK, if it reports one.
  final String? dartVersion,

  /// The directory the SDK is installed in, if it reports one.
  final String? root,
});

/// Finds the Flutter SDK whose `flutter` is on the path, by running
/// `flutter --version` with [runProcess], which defaults to starting a
/// process.
///
/// The finding is known to be `null` if there is no `flutter` to run. It's
/// [Unknown] if `flutter` fails or its output isn't understood. That includes
/// a missing `flutter` on Windows, where the shell that looks for it doesn't
/// say why it failed.
Future<Finding<FlutterSdk?>> detectFlutterSdk({
  ProcessRunner? runProcess,
}) async {
  final ProcessResult result;
  try {
    result = await (runProcess ?? _runFlutter)(
      _flutterExecutable,
      _flutterVersionArguments,
    );
  } on ProcessException catch (e) {
    return e.errorCode == _notFoundErrorCode
        ? const Known(null, Evidence.observedNow)
        : Unknown("can't run `$_flutterExecutable`: ${e.message}");
  }
  if (result.exitCode != 0) {
    final reason = firstLine(result.stderr);
    return Unknown(
      '`$_flutterVersionCommand` exited with code ${result.exitCode}'
      '${reason == null ? '' : ': $reason'}',
    );
  }

  final Object? json;
  try {
    json = jsonDecode('${result.stdout}');
  } on FormatException {
    return const Unknown("the output of `$_flutterVersionCommand` isn't JSON");
  }
  if (json
      case final Map<String, Object?> fields &&
          {'frameworkVersion': final String version}) {
    String? field(String key) => switch (fields[key]) {
      final String value => value,
      _ => null,
    };
    return Known(
      FlutterSdk(
        version: version,
        channel: field('channel'),
        revision: field('frameworkRevision'),
        dartVersion: field('dartSdkVersion'),
        root: field('flutterRoot'),
      ),
      Evidence.observedNow,
    );
  }
  return const Unknown(
    'the output of `$_flutterVersionCommand` has no `frameworkVersion`',
  );
}

const _flutterExecutable = 'flutter';

/// The arguments that make `flutter` report its version as JSON, without
/// checking for a newer version or reporting analytics as a side effect.
const _flutterVersionArguments = [
  '--version',
  '--machine',
  '--no-version-check',
  '--suppress-analytics',
];

/// The command that reports the version, as shown in messages.
const _flutterVersionCommand = '$_flutterExecutable --version';

/// The error code of a [ProcessException] for an executable that wasn't
/// found (`ENOENT`, and `ERROR_FILE_NOT_FOUND` on Windows).
const _notFoundErrorCode = 2;

/// Runs `flutter`, which is a batch file on Windows.
Future<ProcessResult> _runFlutter(String executable, List<String> arguments) =>
    defaultProcessRunner(executable, arguments, runInShell: Platform.isWindows);
