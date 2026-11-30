// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/update/update_controller.dart';
import 'package:easy_dsh/src/update/update_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/update.dart';

Future<void> _openPrompt(
  WidgetTester tester,
  Harness harness,
  UpdateController controller,
) async {
  await harness.pump(tester, update: controller);
  await controller.check(prompt: true);
  await settle(tester);
}

void main() {
  testWidgets('the launch check opens the prompt with the release notes', (
    tester,
  ) async {
    final harness = await Harness.create();
    final controller = testUpdateController();
    addTearDown(controller.dispose);

    await harness.pump(tester, update: controller);
    expect(find.text('Version 0.3.0 is available'), findsNothing);

    await controller.check(prompt: true);
    await settle(tester);

    expect(find.text('Version 0.3.0 is available'), findsOneWidget);
    expect(find.text('Changes'), findsOneWidget);
    expect(find.textContaining('Fixed the tunnel handshake'), findsOneWidget);
    expect(find.text('Update now'), findsOneWidget);
    expect(find.text('Open the release page'), findsOneWidget);
    expect(find.text('Skip this version'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
  });

  testWidgets('the prompt shows the full notes instead of a summary', (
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

    await _openPrompt(tester, harness, controller);

    expect(find.text('Changes'), findsOneWidget);
    // The last line is past the old line/character budget: the whole Markdown
    // is rendered instead of the summary.
    expect(find.textContaining('change number 11'), findsOneWidget);
  });

  testWidgets('Later closes the prompt and does not ask again this run', (
    tester,
  ) async {
    final harness = await Harness.create();
    final controller = testUpdateController();
    addTearDown(controller.dispose);
    await _openPrompt(tester, harness, controller);

    await tester.tap(find.text('Later'));
    await settle(tester);

    expect(find.text('Version 0.3.0 is available'), findsNothing);
    expect(controller.status, UpdateStatus.available);
    expect(controller.skippedVersion, isNull);

    // A manual re-check does not reopen a prompt the user already answered.
    await controller.check(prompt: true);
    await settle(tester);
    expect(find.text('Version 0.3.0 is available'), findsNothing);
  });

  testWidgets(
    'skipping remembers the release and the settings page undoes it',
    (tester) async {
      final harness = await Harness.create();
      final store = MemoryUpdateSkipStore();
      final controller = testUpdateController(skipStore: store);
      addTearDown(controller.dispose);
      await _openPrompt(tester, harness, controller);

      await tester.tap(find.text('Skip this version'));
      await settle(tester);

      expect(find.text('Version 0.3.0 is available'), findsNothing);
      expect(controller.skippedVersion, 'v0.3.0');
      expect(store.skipped, 'v0.3.0');

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await settle(tester);
      final resume = find.text('Offer it again');
      await tester.scrollUntilVisible(
        resume,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('was skipped'), findsOneWidget);

      await tester.tap(resume);
      await settle(tester);

      expect(controller.skippedVersion, isNull);
      expect(store.skipped, isNull);
      expect(find.text('Offer it again'), findsNothing);
    },
  );

  testWidgets('Update now downloads and hands the APK to the installer', (
    tester,
  ) async {
    final harness = await Harness.create();
    final platform = FakeUpdatePlatform();
    final controller = testUpdateController(platform: platform);
    addTearDown(controller.dispose);
    await _openPrompt(tester, harness, controller);

    await tester.tap(find.text('Update now'));
    await settle(tester);

    expect(platform.installedPaths, hasLength(1));
    expect(platform.installedPaths.single, endsWith('.apk'));
    expect(
      find.text('The installer is open. Follow its prompts.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.text('Version 0.3.0 is available'), findsNothing);
  });

  testWidgets(
    'a refused installer explains the permission and offers settings',
    (tester) async {
      final harness = await Harness.create();
      final platform = FakeUpdatePlatform(
        result: const UpdateInstallResult.failed(
          UpdateInstallFailure.permissionDenied,
        ),
      );
      final controller = testUpdateController(platform: platform);
      addTearDown(controller.dispose);
      await _openPrompt(tester, harness, controller);

      await tester.tap(find.text('Update now'));
      await settle(tester);
      expect(find.textContaining('install unknown apps'), findsOneWidget);

      await tester.tap(find.text('Open settings'));
      await settle(tester);
      expect(platform.installSettingsQueries, 1);
    },
  );

  testWidgets('desktop builds offer the release page instead of an install', (
    tester,
  ) async {
    final harness = await Harness.create();
    final controller = testUpdateController(android: false);
    addTearDown(controller.dispose);
    await _openPrompt(tester, harness, controller);

    expect(find.text('Update now'), findsNothing);
    expect(find.text('Open the release page'), findsOneWidget);
  });
}
