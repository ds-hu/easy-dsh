// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/storage/appearance_store.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FileAppearanceStore', () {
    test('round-trips every mode', () async {
      final directory = await Directory.systemTemp.createTemp('easy_dsh_theme');
      addTearDown(() => directory.delete(recursive: true));
      final store = FileAppearanceStore(
        File(p.join(directory.path, 'appearance.json')),
      );

      for (final mode in ThemeMode.values) {
        await store.write(mode);
        expect(await store.read(), mode);
      }
    });

    test('falls back to the system for a missing or damaged file', () async {
      final directory = await Directory.systemTemp.createTemp('easy_dsh_theme');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'appearance.json'));
      final store = FileAppearanceStore(file);

      expect(await store.read(), isNull);

      await file.writeAsString('{not json');
      expect(await store.read(), isNull);

      await file.writeAsString('{"theme":"sepia"}');
      expect(await store.read(), isNull);
    });
  });

  test('the stored spellings are stable', () {
    for (final mode in ThemeMode.values) {
      expect(decodeThemeModeName(themeModeName(mode)), mode);
    }
    expect(decodeThemeModeName(null), isNull);
    expect(decodeThemeModeName('sepia'), isNull);
  });
}
