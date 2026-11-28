// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Harness UI comes from the tunnel, on plain HTTP over the device's
/// loopback. Android blocks that by default since 9, so the manifest has to
/// point at a config that re-permits it for loopback only. These assertions
/// keep the regression from silently returning.
void main() {
  test('Android permits cleartext on loopback and nowhere else', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(
      manifest,
      contains('android:networkSecurityConfig="@xml/network_security_config"'),
    );

    final config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(config, contains('<base-config cleartextTrafficPermitted="false"'));
    final loopback = RegExp(
      r'<domain-config cleartextTrafficPermitted="true">\s*'
      r'<domain includeSubdomains="false">127\.0\.0\.1</domain>',
    );
    expect(loopback.hasMatch(config), isTrue);
    expect(
      config,
      contains('<domain includeSubdomains="false">localhost</domain>'),
    );
  });
}
