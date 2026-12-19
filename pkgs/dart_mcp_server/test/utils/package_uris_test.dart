// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dart_mcp_server/src/utils/package_uris.dart';
import 'package:package_config/package_config.dart';
import 'package:test/test.dart';

void main() {
  group('substitutePackageUris', () {
    final package = Package(
      'my_pkg',
      Uri.parse('file:///work/my%20projects/my_pkg/'),
      packageUriRoot: Uri.parse('file:///work/my%20projects/my_pkg/lib/'),
    );

    test('replaces plain file paths that contain a space', () {
      expect(
        substitutePackageUris(
          '/work/my projects/my_pkg/lib/src/a.dart:3:void main() {}\n'
          '/work/my projects/my_pkg/test/a_test.dart:1:import',
          package,
        ),
        'package:my_pkg/src/a.dart:3:void main() {}\n'
        'package-root:my_pkg/test/a_test.dart:1:import',
      );
    });

    test('still replaces percent-encoded paths', () {
      expect(
        substitutePackageUris(
          '/work/my%20projects/my_pkg/lib/src/a.dart',
          package,
        ),
        'package:my_pkg/src/a.dart',
      );
    });
  });
}
