// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/downloads/download_scope.dart';
import 'package:easy_dsh/src/ui/widgets/top_bar.dart';
import 'package:easy_dsh_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import 'support/e2e.dart';

/// The embedded WebView, on the platforms that have one: the harness page has
/// to arrive through the tunnel and be requested from the app itself. Skips
/// on Linux, where the tunnel is real but the page opens in the system
/// browser, and when no local relay was provided.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupAppLocalizations(const Locale('en'));
  final supported = Platform.isMacOS && testRelayPath != null;

  testWidgets('the embedded WebView loads the harness through the tunnel', (
    tester,
  ) async {
    final world = (await E2eWorld.start())!;
    addTearDown(world.dispose);

    await _openHarness(tester, world, l10n);

    expect(find.byType(InAppWebView), findsOneWidget);

    await pumpUntil(
      (duration) => tester.pump(duration),
      () => world.door.requests >= 2,
      timeout: const Duration(minutes: 1),
      reason: 'the WebView never asked the door for the page',
    );
  }, skip: !supported);

  // The upstream macOS port does not load a window's own URL into the platform
  // view yet, so this pins the app's part: the window opens over the page and
  // closing it leaves the page it opened from.
  testWidgets('a page window opens in-app and the page stays behind it', (
    tester,
  ) async {
    final world = (await E2eWorld.start(openWindow: true))!;
    addTearDown(world.dispose);

    await _openHarness(tester, world, l10n);

    await pumpUntil(
      (duration) => tester.pump(duration),
      () => find.byType(InAppWebView).evaluate().length >= 2,
      timeout: const Duration(minutes: 1),
      reason: 'the page window never opened in the app',
    );
    expect(
      find.text(l10n.browserWindow),
      findsOneWidget,
      reason: 'the window is drawn over the page with its own bar',
    );

    // The app bar's Back button carries the same "Close" tooltip; tap the one
    // inside the window's own bar so only the window closes.
    final windowBar = find.ancestor(
      of: find.text(l10n.browserWindow),
      matching: find.byType(TopBar),
    );
    await tester.tap(
      find.descendant(of: windowBar, matching: find.byTooltip(l10n.close)),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.byType(InAppWebView),
      findsOneWidget,
      reason: 'closing the window leaves the page it opened from',
    );
    expect(find.text(l10n.browserWindow), findsNothing);
  }, skip: !supported);

  // The page's own downloads have no browser behind them: the injected script
  // reads the blob (or same-origin URL) and the app writes a real file. The
  // fixture drives the three shapes that matter — a blob anchor from the file
  // menu, a detached anchor from the Session export, and a page link clicked
  // with a real bubbling event — and this test looks in the folder the
  // world's sink was given.
  testWidgets('the Harness page downloads land in the Downloads folder', (
    tester,
  ) async {
    final world = (await E2eWorld.start(downloads: true))!;
    addTearDown(world.dispose);

    await _openHarness(tester, world, l10n);

    final blob = File(
      p.join(world.downloadDirectory.path, 'easy-dsh-blob.txt'),
    );
    final exported = File(
      p.join(world.downloadDirectory.path, 'easy-dsh-export.txt'),
    );
    final linked = File(
      p.join(world.downloadDirectory.path, 'easy-dsh-link.txt'),
    );
    await pumpUntil(
      (duration) => tester.pump(duration),
      () => blob.existsSync() && exported.existsSync() && linked.existsSync(),
      timeout: const Duration(minutes: 1),
      reason:
          'the page downloads never reached the Downloads folder; check that '
          'BrowserScreen installs harnessDownloadUserScripts, registers '
          'harnessDownloadHandlerName, and that the world provides a '
          'DownloadScope',
    );
    expect(await blob.readAsString(), 'easy dsh blob download\n');
    expect(await exported.readAsString(), 'easy dsh export download\n');
    expect(await linked.readAsString(), 'easy dsh link download\n');
  }, skip: !supported);

  // The gesture script lives inside the page, so the page's fixture drives the
  // injected hook the way a touch swipe would (a Flutter test cannot synthesise
  // WebView touch events) and reports every step through the door; see
  // FakeDoor.gestures. The fixture also carries a hidden Session whose mounted
  // right sidebar must stay untouched, an open drawer that is itself a modal
  // dialog, a fullscreen right panel that covers the page, and a wide layout
  // where the docked right panel closes only for a swipe that starts on it.
  testWidgets('the injected swipe script drives the DSH sidebars', (
    tester,
  ) async {
    final world = (await E2eWorld.start(gestures: true))!;
    addTearDown(world.dispose);

    await _openHarness(tester, world, l10n);

    await pumpUntil(
      (duration) => tester.pump(duration),
      () => world.door.gestureReports.length >= 19,
      timeout: const Duration(minutes: 1),
      reason:
          'the injected gesture script never drove the sidebar controls; '
          'check that BrowserScreen passes browserGestureUserScripts',
    );
    expect(world.door.gestureReports, const [
      'installed',
      'left:open|left=open,right=closed,ghost=open',
      'right:open|left=open,right=open,ghost=open',
      'right:close|left=open,right=closed,ghost=open',
      'left:close|left=closed,right=closed,ghost=open',
      'left:open|left=open,right=closed,ghost=open',
      'ignored|left=open,right=closed,ghost=open',
      'left:close|left=closed,right=closed,ghost=open',
      'right:open|left=closed,right=open,ghost=open',
      'right:close|left=closed,right=closed,ghost=open',
      'ignored|left=closed,right=closed,ghost=open',
      'ignored|left=closed,right=closed,ghost=open',
      'ignored|left=closed,right=closed,ghost=open',
      'ignored|left=closed,right=closed,ghost=open',
      'left:open|left=open,right=closed,ghost=open',
      'left:close|left=closed,right=closed,ghost=open',
      'right:open|left=closed,right=open,ghost=open',
      'left:open|left=open,right=open,ghost=open',
      'right:close|left=open,right=closed,ghost=open',
    ]);
  }, skip: !supported);
}

/// Adds a remote assistant for [world] and opens its Harness page.
Future<void> _openHarness(
  WidgetTester tester,
  E2eWorld world,
  AppLocalizations l10n,
) async {
  await tester.pumpWidget(
    DownloadScope(
      controller: world.downloads,
      child: EasyDshApp(model: world.model),
    ),
  );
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
  await tester.tap(find.widgetWithText(FilledButton, l10n.addAndConnect));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, l10n.connectNow));
  await tester.pump();

  await pumpUntil(
    (duration) => tester.pump(duration),
    () => world.model.isOnline,
    timeout: const Duration(minutes: 3),
    reason: 'the tunnel did not come up',
  );

  await tester.pump(const Duration(milliseconds: 350));
  await tester.tap(find.text(l10n.openHarness));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}
