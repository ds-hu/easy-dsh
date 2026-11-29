// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A Harness UI may be served over plain HTTP on loopback (tunnel, local
/// deployment) or on a LAN/public direct origin whose `dsh web` has no TLS.
/// Android blocks cleartext by default since 9, so the manifest points at a
/// config that re-permits it. These assertions keep the regression from
/// silently returning.
void main() {
  test('Android permits the cleartext origins the three modes can use', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(
      manifest,
      contains('android:networkSecurityConfig="@xml/network_security_config"'),
    );

    final config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(config, contains('<base-config cleartextTrafficPermitted="true"'));
    expect(config, isNot(contains('cleartextTrafficPermitted="false"')));
  });
}
