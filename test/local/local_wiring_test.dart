// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/background/background_run.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/local/server_record.dart';
import 'package:easy_dsh/src/ui/detail/assistant_detail_screen.dart';
import 'package:easy_dsh/src/ui/local/local_management_screen.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/background.dart';
import '../support/harness.dart';
import '../support/local_runtime.dart';
import '../support/local_server_record.dart';

/// The wiring between the app model, the home screen and the two controllers
/// that make a local deployment pleasant: the start stages/hydration read by
/// the model, the eager prewarm the home screen runs, the truthful auto-open
/// branch, and the background keep-alive following the server's phase.
///
/// The controllers themselves are covered by their own tests; these assert the
/// app keeps them connected the way the screens assume.
void main() {
  group('local hydration', () {
    test('reads readiness before the first frame', () async {
      final runtime = _installedRuntime();
      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
      );
      addTearDown(harness.model.dispose);

      // `init` is what runs before `runApp`; without this read the home screen
      // sees `installed == false` for a working deployment and auto-open sends
      // it to the setup screen instead of the Harness.
      expect(harness.model.local?.hydrated, isTrue);
      expect(harness.model.local?.installed, isTrue);
      expect(harness.model.local?.phase, LocalPhase.ready);
    });
  });

  group('home screen', () {
    testWidgets('warms the selected local server after the first frame', (
      tester,
    ) async {
      final runtime = _installedRuntime();
      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
      );
      addTearDown(harness.model.dispose);
      // Before the frame the server is cold: the prewarm is a deliberate
      // post-frame step, not part of `main()` before `runApp`.
      expect(runtime.startCalls, 0);

      await harness.pump(tester);
      expect(
        runtime.startCalls,
        1,
        reason: 'the home screen must warm the local Harness it will open',
      );
      expect(harness.model.local?.phase, LocalPhase.starting);

      runtime.finishStart();
      await settle(tester);
      expect(harness.model.local?.phase, LocalPhase.running);
    });

    testWidgets('an installed local auto-open lands on its detail, not setup', (
      tester,
    ) async {
      final runtime = _installedRuntime();
      final local = testAssistant(
        id: 'local-1',
        label: 'On device',
        kind: AssistantKind.local,
        autoOpen: true,
      );
      final harness = await Harness.create(
        assistants: [local],
        localRuntime: runtime,
      );
      addTearDown(harness.model.dispose);

      await harness.pump(tester);
      expect(harness.model.local?.installed, isTrue);
      expect(
        find.byType(LocalManagementScreen),
        findsNothing,
        reason: 'a deployed environment must not be sent back to setup',
      );
      expect(find.byType(AssistantDetailScreen), findsOneWidget);
      // The detail route starts connecting; leaving the fake start gated keeps
      // the test out of the WebView the real online path would open.
      expect(harness.model.local?.phase, LocalPhase.starting);
    });
  });

  group('adoption across an engine restart', () {
    testWidgets('takes over a server the previous process left running', (
      tester,
    ) async {
      final records = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 3080),
      );
      final checks = <int>[];
      final runtime = _installedRuntime();
      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
        localServerRecords: records,
        localServerCheck: (port) async {
          checks.add(port);
          return true;
        },
      );
      addTearDown(harness.model.dispose);

      // Background running left `dsh web` alive while Android destroyed the
      // engine; the fresh launch adopts it before the first frame.
      expect(checks, [3080]);
      expect(harness.model.local?.phase, LocalPhase.running);
      expect(
        harness.model.local?.serverUri,
        Uri.parse('http://127.0.0.1:3080'),
      );
      expect(harness.model.local?.server?.launchToken, isNull);

      await harness.pump(tester);
      // A warm server is never started a second time.
      expect(runtime.startCalls, 0);
      expect(records.record?.port, 3080);
    });

    testWidgets('drops a stale record and starts a fresh server', (
      tester,
    ) async {
      final records = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 3080),
      );
      final runtime = _installedRuntime();
      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
        localServerRecords: records,
        localServerCheck: (port) async => false,
      );
      addTearDown(harness.model.dispose);

      // The saved port answers nothing: it is dropped and the launch is a
      // normal one.
      expect(records.record, isNull);
      expect(harness.model.local?.phase, LocalPhase.ready);

      await harness.pump(tester);
      final warming = harness.model.prewarmLocal();
      await tester.pump();
      runtime.finishStart();
      await warming;
      await settle(tester);
      expect(runtime.startCalls, 1);
      expect(harness.model.local?.phase, LocalPhase.running);
      // The new server is remembered for the next engine restart.
      expect(records.record?.port, 3080);
    });
  });

  group('background keep-alive', () {
    testWidgets('adds the CPU hint while the local server runs', (
      tester,
    ) async {
      final runtime = _installedRuntime();
      final platform = FakeBackgroundRunPlatform();
      // The opt-in survives a restart: this run must keep holding without the
      // user opening the management screen again.
      final store = MemoryBackgroundRunStore(enabled: true);
      final background = BackgroundRunController(
        platform: platform,
        store: store,
      );
      addTearDown(background.dispose);
      await background.init();
      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
        background: background,
      );
      addTearDown(harness.model.dispose);
      await harness.pump(tester);

      // The opt-in is app-wide: the first localized text starts the keep-alive
      // without waiting for the local server (or any other DSH).
      expect(runtime.startCalls, 1);
      expect(platform.activations, isNotEmpty);
      expect(background.active, isTrue);
      // The shell supplies the localized notification text on the first frame;
      // the controller owns no user-facing strings.
      final l10n = AppLocalizations.of(
        tester.element(find.byType(Scaffold).first),
      );
      expect(
        platform.activations.first.title,
        l10n.backgroundNotificationTitle,
      );
      expect(platform.activations.first.body, l10n.backgroundNotificationBody);

      runtime.finishStart();
      await settle(tester);
      expect(harness.model.local?.phase, LocalPhase.running);
      // A running local server asks for the CPU wake lock; the app-wide
      // keep-alive itself is never restarted or stopped by the server.
      expect(platform.activations.map((call) => call.holdCpu), contains(true));
      expect(platform.deactivations, 0);

      await harness.model.local?.stop();
      await settle(tester);
      expect(harness.model.local?.phase, LocalPhase.ready);
      expect(background.active, isTrue);
      expect(platform.activations.last.holdCpu, isFalse);
      expect(platform.deactivations, 0);
    });

    testWidgets('does nothing without the opt-in', (tester) async {
      final runtime = _installedRuntime();
      final platform = FakeBackgroundRunPlatform();
      final background = BackgroundRunController(
        platform: platform,
        store: MemoryBackgroundRunStore(),
      );
      addTearDown(background.dispose);
      await background.init();

      final harness = await Harness.create(
        assistants: [
          testAssistant(
            id: 'local-1',
            label: 'On device',
            kind: AssistantKind.local,
          ),
        ],
        localRuntime: runtime,
        background: background,
      );
      addTearDown(harness.model.dispose);
      await harness.pump(tester);
      // The server is warming exactly as in the opted-in case, but nothing may
      // be started without the user's choice.
      expect(runtime.startCalls, 1);
      expect(platform.activations, isEmpty);
      expect(background.active, isFalse);

      runtime.finishStart();
      await settle(tester);
      expect(platform.activations, isEmpty);
    });
  });
}

/// A runtime whose probe reports a ready environment.
FakeLocalRuntime _installedRuntime() =>
    FakeLocalRuntime()
      ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
