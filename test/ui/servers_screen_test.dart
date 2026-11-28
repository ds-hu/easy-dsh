// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/theme/tokens.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('empty book leads to adding the first server', (tester) async {
    final harness = await Harness.create();
    await harness.pump(tester);
    expect(find.text(l10n.emptyTitle), findsOneWidget);
    expect(find.text(l10n.emptyBody), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    expect(find.text(l10n.addTitle), findsOneWidget);
    expect(find.text(l10n.keyTitle), findsNothing);
  });

  testWidgets('adding a server shows its key and connects', (tester) async {
    final harness = await Harness.create();
    await harness.pump(tester, size: const Size(420, 1000));

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, testServer().address);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('nodekey:ffff'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.addAndConnect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.keyTitle), findsOneWidget);
    expect(find.textContaining('nodekey:new'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.connectNow));
    await settle(tester);

    expect(harness.tunnel.sessions, hasLength(1));
    expect(harness.model.book.servers, hasLength(1));
    expect(find.text(l10n.openHarness), findsNothing);

    harness.tunnel.last
      ..becomeOnline()
      ..reportPath(latency: const Duration(milliseconds: 12));
    await settle(tester);
    expect(find.text(l10n.openHarness), findsOneWidget);
    expect(find.text('12 ms · direct'), findsOneWidget);
  });

  testWidgets('a bad address is explained, not swallowed', (tester) async {
    final harness = await Harness.create(answerInspect: false);
    await harness.pump(tester, size: const Size(420, 1000));

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'hello there');
    await tester.tap(find.widgetWithText(FilledButton, l10n.addAndConnect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.inviteNoAddress), findsOneWidget);
    expect(find.text(l10n.keyTitle), findsNothing);
    expect(harness.model.book.isEmpty, isTrue);
  });

  testWidgets('list rows carry name, address tail and status', (tester) async {
    final harness = await Harness.create(
      servers: [testServer(label: 'Study Mac')],
    );
    await harness.pump(tester);
    expect(find.text('Study Mac'), findsOneWidget);
    expect(find.textContaining('· 13080'), findsOneWidget);
    expect(find.text(l10n.serversTitle), findsOneWidget);
  });

  testWidgets('wide layout selects a server into the instrument pane', (
    tester,
  ) async {
    final harness = await Harness.create(
      servers: [
        testServer(id: 'a', label: 'Home'),
        testServer(id: 'b', label: 'Study', lastOpenedAt: DateTime.utc(2026)),
      ],
    );
    await harness.pump(tester, size: const Size(1280, 900));
    expect(find.text(l10n.serversTitle), findsOneWidget);
    expect(find.text(l10n.sectionKey), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(harness.model.selectedServer?.id, 'a');
    expect(find.text(l10n.sectionKey), findsOneWidget);
  });

  testWidgets('a damaged store offers a reset instead of failing silently', (
    tester,
  ) async {
    final harness = await Harness.create(damaged: true);
    await harness.pump(tester);
    expect(find.text(l10n.storageErrorTitle), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.resetStorage));
    await tester.pumpAndSettle();
    expect(find.text(l10n.emptyTitle), findsOneWidget);
    expect(harness.model.loadError, isNull);
  });

  testWidgets('night shift: the dark theme follows the platform', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final harness = await Harness.create();
    await harness.pump(tester);
    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(
      Theme.of(context).extension<DshColors>()?.backdrop,
      const Color(0xFF0B110F),
    );
  });
}
