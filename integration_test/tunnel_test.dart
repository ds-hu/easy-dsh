// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/platform/capabilities.dart';
import 'package:easy_dsh_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/e2e.dart';

/// The whole client, driven the way a person drives it: paste the address,
/// add, connect, and then reach the door through the loopback port the app
/// bound. Runs hermetically against a local relay; skips when there is none.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(const Locale('en'));
  final relayPresent = testRelayPath != null;

  testWidgets('paste, connect, and reach the Harness door through the app', (
    tester,
  ) async {
    final world = (await E2eWorld.start())!;
    addTearDown(world.dispose);

    await tester.pumpWidget(EasyDshApp(model: world.model));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addRemote));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addViaPlugin));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, world.address);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('nodekey:'), findsWidgets);

    await tester.tap(find.widgetWithText(FilledButton, l10n.addAndConnect));
    await tester.pumpAndSettle();
    expect(find.text(l10n.keyTitle), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.connectNow));
    await tester.pump();

    await pumpUntil(
      (duration) => tester.pump(duration),
      () => world.model.isOnline,
      timeout: const Duration(minutes: 3),
      reason: 'the tunnel did not come up',
    );

    final status = world.model.status;
    expect(status.path, isNotNull);
    expect(status.path!.latency, greaterThan(Duration.zero));
    expect(status.localPort, isNotNull);
    final base = status.localUri!;

    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(l10n.openHarness), findsOneWidget);

    // The door is reachable exactly as a browser would reach it.
    final http = HttpClient();
    addTearDown(http.close);
    final request = await http.getUrl(base.replace(path: '/'));
    request.followRedirects = false;
    final bootstrap = await request.close();
    expect(bootstrap.statusCode, HttpStatus.seeOther);
    final cookie = bootstrap.cookies.firstWhere(
      (value) => value.name == FakeDoor.cookieName,
    );
    await bootstrap.drain<void>();

    final pageRequest = await http.getUrl(base.replace(path: '/'));
    pageRequest.headers.set(
      HttpHeaders.cookieHeader,
      '${FakeDoor.cookieName}=${cookie.value}',
    );
    final page = await pageRequest.close();
    final body = await page.transform(utf8.decoder).join();
    expect(page.statusCode, HttpStatus.ok);
    expect(body, contains(FakeDoor.pageTitle));

    // Opening the harness either embeds it or hands the address to the
    // system browser, depending on the platform.
    await tester.tap(find.text(l10n.openHarness));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    if (!Capabilities.browserMode.hasWebView) {
      expect(find.text(l10n.externalTitle), findsOneWidget);
      expect(world.opened.single, base);
    }
  }, skip: !relayPresent);
}
