// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/app.dart';
import 'package:easy_dsh/src/background/background_run.dart';
import 'package:easy_dsh/src/ui/about/about_screen.dart';
import 'package:easy_dsh/src/update/update_controller.dart';
import 'package:easy_dsh/src/update/update_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/background.dart';
import '../support/harness.dart';
import '../support/update.dart';

Future<void> _pumpAbout(
  WidgetTester tester,
  Harness harness,
  UpdateController controller,
) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    EasyDshApp(
      model: harness.model,
      update: controller,
      home: const AboutScreen(),
    ),
  );
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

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

  testWidgets('a build without an update controller shows no update group', (
    tester,
  ) async {
    final harness = await Harness.create();
    await harness.pump(tester, home: const AboutScreen());

    expect(find.text('App updates'), findsNothing);
    expect(find.text('Check for updates'), findsNothing);
  });

  testWidgets('Settings owns the background-running switch', (tester) async {
    final platform = FakeBackgroundRunPlatform();
    final store = MemoryBackgroundRunStore();
    final background = BackgroundRunController(
      platform: platform,
      store: store,
    );
    addTearDown(background.dispose);
    await background.init();
    final harness = await Harness.create(background: background);
    addTearDown(harness.model.dispose);
    await harness.pump(tester, home: const AboutScreen());

    expect(find.text('Background running'), findsOneWidget);
    expect(find.text('Only while Easy DSH is open'), findsOneWidget);

    await _tap(tester, find.text('Allow background running'));

    expect(store.enabled, isTrue);
    expect(background.enabled, isTrue);
    // The switch belongs to the app and starts the keep-alive immediately;
    // no local DSH has to be running (or is started) for that.
    expect(find.text('Easy DSH is running in the background'), findsOneWidget);
    expect(find.text('Turn off'), findsOneWidget);

    await _tap(tester, find.text('Turn off'));

    expect(store.writes, [true, false]);
    expect(background.enabled, isFalse);
    expect(find.text('Only while Easy DSH is open'), findsOneWidget);
  });

  testWidgets('a platform without background running shows no section', (
    tester,
  ) async {
    final platform = FakeBackgroundRunPlatform(
      statusValue: backgroundStatus(supported: false),
    );
    final background = BackgroundRunController(
      platform: platform,
      store: MemoryBackgroundRunStore(),
    );
    addTearDown(background.dispose);
    await background.init();
    final harness = await Harness.create(background: background);
    addTearDown(harness.model.dispose);
    await harness.pump(tester, home: const AboutScreen());

    expect(find.text('Background running'), findsNothing);
    expect(find.text('Allow background running'), findsNothing);
  });

  testWidgets('the update group checks and reports the current version', (
    tester,
  ) async {
    final harness = await Harness.create();
    final controller = testUpdateController(
      fetchRelease: fakeReleaseFetcher(
        document: updateReleaseDocument(tag: 'v0.2.1'),
      ),
    );
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    expect(find.text('App updates'), findsOneWidget);
    await _tap(tester, find.text('Check for updates'));

    expect(find.text('Easy DSH is up to date.'), findsOneWidget);
    expect(controller.status, UpdateStatus.upToDate);
  });

  testWidgets('an available update downloads and hands off to the installer', (
    tester,
  ) async {
    final harness = await Harness.create();
    final platform = FakeUpdatePlatform();
    final controller = testUpdateController(platform: platform);
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));
    expect(find.text('Version 0.3.0 is available'), findsOneWidget);
    expect(find.text('Changes'), findsOneWidget);
    expect(find.textContaining('Fixed the tunnel handshake'), findsOneWidget);

    await _tap(tester, find.text('Download update'));
    expect(find.text('Install update'), findsOneWidget);

    await _tap(tester, find.text('Install update'));
    expect(platform.installedPaths, hasLength(1));
    expect(platform.installedPaths.single, endsWith('.apk'));
    expect(
      find.text('The installer is open. Follow its prompts.'),
      findsOneWidget,
    );
  });

  testWidgets('the update group shows the full notes instead of a summary', (
    tester,
  ) async {
    final harness = await Harness.create();
    final notes = <String>[
      '## Changes',
      for (var index = 0; index < 12; index++) '- change number $index',
    ].join('\n');
    final controller = testUpdateController(
      fetchRelease: fakeReleaseFetcher(
        document: updateReleaseDocument(notes: notes),
      ),
    );
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));

    expect(find.text('Changes'), findsOneWidget);
    // The last line is past the old line/character budget: the whole Markdown
    // is rendered instead of the summary.
    expect(find.textContaining('change number 11'), findsOneWidget);
  });

  testWidgets('a failed check shows the reason and a retry', (tester) async {
    final harness = await Harness.create();
    final controller = testUpdateController(
      fetchRelease: fakeReleaseFetcher(error: StateError('offline')),
    );
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));

    expect(
      find.text('Could not check for updates. Check the network and retry.'),
      findsOneWidget,
    );
    expect(find.text('Check for updates'), findsOneWidget);
  });

  testWidgets('a signature mismatch explains the one-time uninstall', (
    tester,
  ) async {
    final harness = await Harness.create();
    final platform = FakeUpdatePlatform(
      result: const UpdateInstallResult.failed(
        UpdateInstallFailure.signatureMismatch,
        detail: 'different key',
      ),
    );
    final controller = testUpdateController(platform: platform);
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));
    await _tap(tester, find.text('Download update'));
    await _tap(tester, find.text('Install update'));

    expect(find.textContaining('Uninstall it'), findsOneWidget);
    expect(find.text('Open the release page'), findsOneWidget);
  });

  testWidgets('a denied install permission opens the system settings', (
    tester,
  ) async {
    final harness = await Harness.create();
    final platform = FakeUpdatePlatform(
      result: const UpdateInstallResult.failed(
        UpdateInstallFailure.permissionDenied,
      ),
    );
    final controller = testUpdateController(platform: platform);
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));
    await _tap(tester, find.text('Download update'));
    await _tap(tester, find.text('Install update'));

    expect(
      find.textContaining('Allow Easy DSH to install unknown apps'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Open settings'));
    expect(platform.installSettingsQueries, 1);
  });

  testWidgets('a missing APK offers a fresh download', (tester) async {
    final harness = await Harness.create();
    final platform = FakeUpdatePlatform(
      result: const UpdateInstallResult.failed(
        UpdateInstallFailure.fileMissing,
      ),
    );
    final controller = testUpdateController(platform: platform);
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));
    await _tap(tester, find.text('Download update'));
    await _tap(tester, find.text('Install update'));

    expect(
      find.text('The downloaded file is missing. Download the update again.'),
      findsOneWidget,
    );

    await _tap(tester, find.text('Download update'));
    expect(find.text('Install update'), findsOneWidget);
  });

  testWidgets('a desktop build offers the release page instead of an APK', (
    tester,
  ) async {
    final harness = await Harness.create();
    final opened = <Uri>[];
    final controller = testUpdateController(
      android: false,
      openLink: (uri) async {
        opened.add(uri);
        return true;
      },
    );
    addTearDown(controller.dispose);
    await _pumpAbout(tester, harness, controller);

    await _tap(tester, find.text('Check for updates'));
    expect(find.text('Version 0.3.0 is available'), findsOneWidget);

    await _tap(tester, find.text('Open the release page'));
    expect(
      opened.single.toString(),
      'https://github.com/ds-hu/easy-dsh/releases/tag/v0.3.0',
    );
  });
}
