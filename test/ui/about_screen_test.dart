// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/about/about_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  testWidgets('the appearance picker changes the theme and stores it', (
    tester,
  ) async {
    final harness = await Harness.create();
    await harness.pump(tester, home: const AboutScreen());

    final darkLabel = find.text('Dark');
    expect(darkLabel, findsOneWidget);
    expect(Theme.of(tester.element(darkLabel)).brightness, Brightness.light);

    await tester.tap(darkLabel);
    await settle(tester);

    expect(harness.model.themeMode, ThemeMode.dark);
    expect(harness.appearance.mode, ThemeMode.dark);
    expect(harness.appearance.writes, 1);
    expect(Theme.of(tester.element(darkLabel)).brightness, Brightness.dark);

    await tester.tap(find.text('Follow system'));
    await settle(tester);
    expect(harness.model.themeMode, ThemeMode.system);
    expect(Theme.of(tester.element(darkLabel)).brightness, Brightness.light);
  });
}
