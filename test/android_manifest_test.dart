// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android WebView will not open a microphone capture device with only
/// `RECORD_AUDIO`: its audio manager also requires `MODIFY_AUDIO_SETTINGS`
/// (normal, install-time), and without it `getUserMedia` fails with
/// `NotReadableError: Could not start audio source` before any `AudioRecord`
/// exists. Keeping both declared is what makes the in-app Harness voice input
/// start.
void main() {
  test('Android declares both permissions WebView needs for audio capture', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();

    expect(manifest, contains('android.permission.RECORD_AUDIO'));
    expect(manifest, contains('android.permission.MODIFY_AUDIO_SETTINGS'));
  });
}
