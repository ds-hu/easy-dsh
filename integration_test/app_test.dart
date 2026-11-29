// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/e2e.dart';

/// The app boots with the real native library and a private in-memory store:
/// no network, no tunnel. This is the "does it launch" test for every desktop.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('the app launches into the server list', (tester) async {
    final built = await buildModel();
    addTearDown(built.model.dispose);

    await tester.pumpWidget(EasyDshApp(model: built.model));
    await tester.pumpAndSettle();

    expect(find.text(l10n.appName), findsWidgets);
    final hasEmptyState = find.text(l10n.emptyTitle).evaluate().isNotEmpty;
    final hasList = find.text(l10n.serversTitle).evaluate().isNotEmpty;
    expect(
      hasEmptyState || hasList,
      isTrue,
      reason: 'the home screen must show either the empty state or the list',
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text(l10n.settingsTitle), findsWidgets);
    // The page scrolls now that it carries the appearance picker, the update
    // group and the about section.
    await tester.scrollUntilVisible(
      find.text(l10n.aboutDisclaimer),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text(l10n.aboutDisclaimer), findsOneWidget);
  });

  testWidgets('a malformed address is refused without a crash', (tester) async {
    final built = await buildModel();
    addTearDown(built.model.dispose);

    await tester.pumpWidget(EasyDshApp(model: built.model));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addRemote));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addViaPlugin));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'not an address');
    await tester.tap(find.widgetWithText(FilledButton, l10n.addAndConnect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.inviteNoAddress), findsOneWidget);
    expect(find.text(l10n.keyTitle), findsNothing);
  });
}
