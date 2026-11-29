// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the About version mirrors pubspec', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final line = RegExp(
      r'^version: (\S+)$',
      multiLine: true,
    ).firstMatch(pubspec)?.group(1);
    expect(line, isNotNull, reason: 'pubspec has no version line');
    final pubspecVersion = line!.split('+').first;
    expect(appVersion, pubspecVersion);
  });
}
