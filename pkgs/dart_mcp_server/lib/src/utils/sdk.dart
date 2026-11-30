// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:cli_util/cli_util.dart' as cli_util;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

/// An interface class that provides a single getter of type [Sdk].
///
/// This provides information about the Dart and Flutter sdks, if available.
abstract interface class SdkSupport {
  Sdk get sdk;
}

/// Information about the Dart and Flutter SDKs, if available.
class Sdk {
  /// The path to the root of the Dart SDK.
  final String? dartSdkPath;

  /// The path to the root of the Flutter SDK.
  final String? flutterSdkPath;

  /// Where [dartSdkPath] came from, for error messages, for example
  /// "the DART_ROOT environment variable".
  final String? dartSdkSource;

  Sdk({this.dartSdkPath, this.flutterSdkPath, this.dartSdkSource});

  /// Creates an [Sdk] from the path to the Dart SDK.
  ///
  /// If no [dartSdkPath] is given, this will attempt to find one by
  /// first looking for `DART_ROOT` and `DART_SDK` environment variables, and
  /// then using `package:cli_util`'s [cli_util.sdkPath] (checking
  /// [Platform.resolvedExecutable], `PATH`, and `FLUTTER_ROOT`), or
  /// `<flutterSdkPath>/bin/cache/dart-sdk` if a Flutter SDK is configured.
  ///
  /// Validates any explicitly configured Dart SDK path by checking for the
  /// `version` file.
  ///
  /// If no [flutterSdkPath] is given, this will check `FLUTTER_ROOT` and
  /// `FLUTTER_SDK`, and otherwise search up from the resolved Dart SDK path to
  /// see if it is nested inside a Flutter SDK.
  factory Sdk.find({
    String? dartSdkPath,
    String? flutterSdkPath,
    Map<String, String>? environment,
    @visibleForTesting String? resolvedExecutable,
  }) {
    final hasCustomEnvironment = environment != null;
    environment ??= Platform.environment;
    final executable = resolvedExecutable ?? Platform.resolvedExecutable;
    flutterSdkPath ??=
        environment['FLUTTER_ROOT'] ?? environment['FLUTTER_SDK'];

    String? dartSdkSource;
    var explicitDartSdk = false;
    if (dartSdkPath != null) {
      dartSdkSource =
          'an explicitly given path (typically the --dart-sdk argument)';
      explicitDartSdk = true;
    } else if (environment['DART_ROOT'] case final root? when root.isNotEmpty) {
      dartSdkPath = root;
      dartSdkSource = 'the DART_ROOT environment variable';
      explicitDartSdk = true;
    } else if (environment['DART_SDK'] case final sdk? when sdk.isNotEmpty) {
      dartSdkPath = sdk;
      dartSdkSource = 'the DART_SDK environment variable';
      explicitDartSdk = true;
    } else {
      final exeSdkCandidate = p.dirname(p.dirname(executable));
      if (cli_util.isValidSdkPath(exeSdkCandidate) ||
          File(exeSdkCandidate.child('version')).existsSync()) {
        dartSdkPath = exeSdkCandidate;
        dartSdkSource = 'the executable running the server ($executable)';
      } else if ((!hasCustomEnvironment || resolvedExecutable != null) &&
          cli_util.sdkPath != null) {
        final resolvedSdk = cli_util.sdkPath!;
        dartSdkPath = resolvedSdk;
        if (flutterSdkPath != null &&
            p.equals(
              resolvedSdk,
              flutterSdkPath.child('bin').child('cache').child('dart-sdk'),
            )) {
          dartSdkSource = switch (environment) {
            {'FLUTTER_ROOT': final r} when r.isNotEmpty =>
              'the FLUTTER_ROOT environment variable',
            {'FLUTTER_SDK': final s} when s.isNotEmpty =>
              'the FLUTTER_SDK environment variable',
            _ => 'the Flutter SDK ($flutterSdkPath)',
          };
        } else {
          dartSdkSource = 'the PATH environment variable';
        }
      }
    }

    if (dartSdkPath == null && !explicitDartSdk && flutterSdkPath != null) {
      final candidate = flutterSdkPath
          .child('bin')
          .child('cache')
          .child('dart-sdk');
      if (File(candidate.child('version')).existsSync()) {
        dartSdkPath = candidate;
        dartSdkSource = switch (environment) {
          {'FLUTTER_ROOT': final r} when r.isNotEmpty =>
            'the FLUTTER_ROOT environment variable',
          {'FLUTTER_SDK': final s} when s.isNotEmpty =>
            'the FLUTTER_SDK environment variable',
          _ => 'the Flutter SDK ($flutterSdkPath)',
        };
      }
    }

    if (dartSdkPath != null) {
      final versionFile = dartSdkPath.child('version');
      if (!File(versionFile).existsSync()) {
        if (explicitDartSdk) {
          throw ArgumentError('Invalid Dart SDK path: $dartSdkPath');
        }
        dartSdkPath = null;
        dartSdkSource = null;
      }
    }

    // Check if this is nested inside a Flutter SDK.
    if (dartSdkPath != null) {
      if (dartSdkPath.parent case final cacheDir
          when cacheDir.basename == 'cache' && flutterSdkPath == null) {
        if (cacheDir.parent case final binDir when binDir.basename == 'bin') {
          final flutterExecutable = binDir.child(
            'flutter${Platform.isWindows ? '.bat' : ''}',
          );
          if (File(flutterExecutable).existsSync()) {
            flutterSdkPath = binDir.parent;
          }
        }
      }
    }

    return Sdk(
      dartSdkPath: dartSdkPath,
      flutterSdkPath: flutterSdkPath,
      dartSdkSource: dartSdkSource,
    );
  }

  /// The path to the `dart` executable.
  ///
  /// Throws an [ArgumentError] if [dartSdkPath] is `null`.
  String get dartExecutablePath =>
      dartSdkPath
          ?.child('bin')
          .child('dart${Platform.isWindows ? '.exe' : ''}') ??
      (throw ArgumentError(
        'Dart SDK location unknown, try setting the DART_ROOT environment '
        'variable.',
      ));

  /// The path to the `flutter` executable.
  ///
  /// Throws an [ArgumentError] if [flutterSdkPath] is `null`.
  String get flutterExecutablePath =>
      flutterSdkPath
          ?.child('bin')
          .child('flutter${Platform.isWindows ? '.bat' : ''}') ??
      (throw ArgumentError(_flutterSdkUnknownMessage));

  String get _flutterSdkUnknownMessage {
    final usingDart = switch ((dartSdkPath, dartSdkSource)) {
      (final path?, final source?) =>
        'The server is using the Dart SDK at $path, from $source, which is '
            'not inside a Flutter SDK. ',
      (final path?, null) =>
        'The server is using the Dart SDK at $path, which is not inside a '
            'Flutter SDK. ',
      _ => '',
    };
    return 'Flutter SDK location unknown. $usingDart'
        'To work on Flutter projects, start the server with the `dart` '
        'executable from a Flutter SDK (<flutter>/bin/dart), pass '
        '--flutter-sdk, or set the FLUTTER_SDK environment variable.';
  }
}

extension on String {
  String get basename => p.basename(this);
  String child(String path) => p.join(this, path);
  String get parent => p.dirname(this);
}
