// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/background/background_run.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/ui/about/about_screen.dart';
import 'package:easy_dsh/src/ui/local/local_management_screen.dart';
import 'package:easy_dsh/src/ui/local/local_setup_screen.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/background.dart';
import '../support/harness.dart';
import '../support/local_runtime.dart';

/// The everyday configuration screens keep the ordinary path short: a first
/// run says what will happen and offers one button, and the technical choices
/// and readouts live behind "Advanced settings" / "Details". These tests pin
/// that hierarchy so a later change cannot quietly put Node, PRoot, ports and
/// environment variables back in front of a non-technical user.
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  Future<void> open(WidgetTester tester, String title) async {
    final finder = find.text(title);
    // The management list is lazy: a disclosure below the fold is not built
    // until it is scrolled near.
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        300,
        scrollable: find.byType(Scrollable).first,
      );
    }
    expect(finder, findsOneWidget, reason: '"$title" should be collapsed');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  FakeLocalRuntime installedRuntime() =>
      FakeLocalRuntime()
        ..probeResult = const LocalProbe(
          supported: true,
          rootfsReady: true,
          distroLabel: 'Ubuntu 24.04',
          arch: 'arm64',
          nodeVersion: 'v24.9.0',
          diskBytes: 2 * 1024 * 1024 * 1024,
        );

  testWidgets('first run shows the plain promise before any Linux choice', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..probeResult = const LocalProbe(
        supported: true,
        diskBytes: 2 * 1024 * 1024 * 1024,
      )
      ..distroOptions = const [
        LocalDistroOption(
          id: 'ubuntu-24.04',
          label: 'Ubuntu 24.04',
          detail: 'arm64 · ~33 MB',
        ),
        LocalDistroOption(
          id: 'ubuntu-26.04',
          label: 'Ubuntu 26.04',
          detail: 'arm64 · ~35 MB',
        ),
      ];
    final local = testAssistant(
      id: 'local-1',
      label: 'On device',
      kind: AssistantKind.local,
    );
    final harness = await Harness.create(
      assistants: [local],
      localRuntime: runtime,
    );
    addTearDown(harness.model.dispose);

    await harness.pump(
      tester,
      home: LocalSetupScreen(assistant: local),
      size: const Size(420, 1000),
    );

    // What a first-time user needs: what will happen, what it costs, one
    // button.
    expect(find.text(l10n.localBody), findsOneWidget);
    expect(find.text(l10n.localNeedsNetwork), findsOneWidget);
    expect(find.text(l10n.localNoAdmin), findsOneWidget);
    expect(find.widgetWithText(FilledButton, l10n.localDeploy), findsOneWidget);

    // No distribution list, port or Node.js version before asking for them.
    expect(find.text(l10n.localDistroHelp), findsNothing);
    expect(find.text(l10n.localEnvironment), findsNothing);
    expect(find.text(l10n.localPort), findsNothing);
    expect(find.text(l10n.fieldNode), findsNothing);

    await open(tester, l10n.advanced);
    expect(find.text(l10n.localDistroHelp), findsOneWidget);
    expect(find.text('Ubuntu 24.04'), findsOneWidget);

    await open(tester, l10n.details);
    expect(find.text(l10n.localEnvironment), findsOneWidget);
    expect(find.text(l10n.localPort), findsOneWidget);
    expect(find.text(l10n.fieldNode), findsOneWidget);
  });

  testWidgets('management keeps facts and maintenance out of the way', (
    tester,
  ) async {
    final local = testAssistant(
      id: 'local-1',
      label: 'On device',
      kind: AssistantKind.local,
    );
    final background = BackgroundRunController(
      platform: FakeBackgroundRunPlatform(),
      store: MemoryBackgroundRunStore(),
    );
    addTearDown(background.dispose);
    await background.init();
    final harness = await Harness.create(
      assistants: [local],
      localRuntime: installedRuntime(),
      background: background,
    );
    addTearDown(harness.model.dispose);

    await harness.pump(
      tester,
      home: LocalManagementScreen(assistant: local),
      size: const Size(420, 1000),
    );

    expect(find.text(l10n.openHarness), findsOneWidget);
    expect(find.text(l10n.sectionUpdates), findsOneWidget);
    expect(find.text(l10n.sectionFiles), findsOneWidget);
    expect(find.text(l10n.localFiles), findsOneWidget);
    expect(find.text(l10n.sectionStartup), findsOneWidget);

    // Runtime facts, logs, environment variables and the destructive actions
    // are technical; none of them is on the first screen.
    expect(find.text(l10n.fieldArch), findsNothing);
    expect(find.text(l10n.localLogs), findsNothing);
    expect(find.text(l10n.localEnv), findsNothing);
    expect(find.text(l10n.removeDeployment), findsNothing);

    await open(tester, l10n.advanced);
    expect(find.text(l10n.localEnv), findsOneWidget);
    expect(find.text(l10n.removeDeployment), findsOneWidget);
    expect(find.text(l10n.fieldArch), findsNothing);
    // Background running is a device preference now, owned by Settings; one
    // deployment's advanced group must not carry it again.
    expect(find.text(l10n.sectionBackground), findsNothing);

    await open(tester, l10n.details);
    expect(find.text(l10n.fieldArch), findsOneWidget);
    expect(find.text(l10n.localLogs), findsOneWidget);
  });

  testWidgets('about hides the tunnel build behind Details', (tester) async {
    final harness = await Harness.create();
    addTearDown(harness.model.dispose);
    await harness.pump(tester, home: const AboutScreen());

    expect(find.text(l10n.aboutDiagnostics), findsOneWidget);
    expect(find.textContaining('libtailcat'), findsNothing);

    await open(tester, l10n.details);
    expect(find.textContaining('libtailcat'), findsWidgets);
  });
}
