// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:manual_evals/manual_evals.dart';
import 'package:test/test.dart';

void main() {
  test('currentDartSdk is the SDK that runs the test', () {
    final Known(value: sdk, :evidence) = currentDartSdk();

    expect(sdk.version, matches(RegExp(r'^\d+\.\d+\.\d+[-.\w]*$')));
    expect(Platform.version, startsWith('${sdk.version} '));
    expect(sdk.executable, Platform.resolvedExecutable);
    expect(evidence, Evidence.observedNow);
  });

  group('detectFlutterSdk', () {
    /// A process runner that reports that the process exited with
    /// [exitCode] after writing [stdout] and [stderr].
    ProcessRunner runnerReporting({
      int exitCode = 0,
      String stdout = '',
      String stderr = '',
    }) =>
        (executable, arguments) async =>
            ProcessResult(0, exitCode, stdout, stderr);

    /// A process runner that fails to start the process with [errorCode].
    ProcessRunner runnerThrowing(String message, int errorCode) =>
        (executable, arguments) =>
            throw ProcessException(executable, arguments, message, errorCode);

    Matcher isUnknown(Object? reason) =>
        isA<Unknown>().having((unknown) => unknown.reason, 'reason', reason);

    test('runs flutter and reads the version it reports', () async {
      final ranWith = <String>[];

      final finding = await detectFlutterSdk(
        runProcess: (executable, arguments) async {
          ranWith.addAll([executable, ...arguments]);
          return ProcessResult(
            0,
            0,
            jsonEncode({
              'frameworkVersion': '3.41.0',
              'channel': 'stable',
              'repositoryUrl': 'https://github.com/flutter/flutter.git',
              'frameworkRevision': 'abc123',
              'engineRevision': 'def456',
              'dartSdkVersion': '3.13.4',
              'devToolsVersion': '2.50.0',
              'flutterVersion': '3.41.0',
              'flutterRoot': '/sdks/flutter',
            }),
            '',
          );
        },
      );

      expect(ranWith.take(3), ['flutter', '--version', '--machine']);
      // Finding the version must not have side effects.
      expect(
        ranWith,
        containsAll(['--no-version-check', '--suppress-analytics']),
      );
      final Known(value: sdk!, :evidence) = finding as Known<FlutterSdk?>;
      expect(sdk.version, '3.41.0');
      expect(sdk.channel, 'stable');
      expect(sdk.revision, 'abc123');
      expect(sdk.dartVersion, '3.13.4');
      expect(sdk.root, '/sdks/flutter');
      expect(evidence, Evidence.observedNow);
    });

    test('leaves out the details that flutter does not report', () async {
      final finding = await detectFlutterSdk(
        runProcess: runnerReporting(
          stdout: '{"frameworkVersion": "3.41.0", "channel": 7}',
        ),
      );

      final Known(value: sdk!) = finding as Known<FlutterSdk?>;
      expect(sdk.version, '3.41.0');
      expect(sdk.channel, isNull);
      expect(sdk.revision, isNull);
      expect(sdk.dartVersion, isNull);
      expect(sdk.root, isNull);
    });

    test('knows there is no SDK when flutter is not found', () async {
      final finding = await detectFlutterSdk(
        runProcess: runnerThrowing('No such file or directory', 2),
      );

      expect(
        finding,
        isA<Known<FlutterSdk?>>()
            .having((known) => known.value, 'value', isNull)
            .having(
              (known) => known.evidence,
              'evidence',
              Evidence.observedNow,
            ),
      );
    });

    test('is unknown when flutter cannot be run', () async {
      expect(
        await detectFlutterSdk(
          runProcess: runnerThrowing('Permission denied', 13),
        ),
        isUnknown("can't run `flutter`: Permission denied"),
      );
    });

    test('is unknown when flutter fails, and says why', () async {
      expect(
        await detectFlutterSdk(
          runProcess: runnerReporting(
            exitCode: 1,
            stderr: "\n'flutter' is not recognized as a command,\nor file.\n",
          ),
        ),
        isUnknown(
          "`flutter --version` exited with code 1: 'flutter' is not "
          'recognized as a command,',
        ),
      );
      expect(
        await detectFlutterSdk(runProcess: runnerReporting(exitCode: 70)),
        isUnknown('`flutter --version` exited with code 70'),
      );
    });

    for (final (description, output, reason) in [
      ('is not JSON', 'Welcome to Flutter!', "isn't JSON"),
      ('is not an object', '["3.41.0"]', 'has no `frameworkVersion`'),
      ('has no version', '{"channel": "stable"}', 'has no `frameworkVersion`'),
      (
        'has a version that is not a string',
        '{"frameworkVersion": 3}',
        'has no `frameworkVersion`',
      ),
    ]) {
      test('is unknown when the output $description', () async {
        expect(
          await detectFlutterSdk(runProcess: runnerReporting(stdout: output)),
          isUnknown('the output of `flutter --version` $reason'),
        );
      });
    }
  });
}
