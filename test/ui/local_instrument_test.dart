// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/local/local_controller.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/ui/detail/assistant_detail_screen.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/local_runtime.dart';

/// The local instrument is the screen's answer to "what is it doing?": while a
/// start runs it must name the real step and show the server's newest line, so
/// a slow PRoot boot reads as progress instead of a stuck spinner. The stage
/// itself is covered by the controller tests; these pin that the screen uses
/// it.
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  Future<(Harness, FakeLocalRuntime)> localDetail(
    WidgetTester tester, {
    bool reportBooting = true,
  }) async {
    final runtime = FakeLocalRuntime()
      ..probeResult = const LocalProbe(supported: true, rootfsReady: true)
      ..reportBootingImmediately = reportBooting;
    final assistant = testAssistant(
      id: 'local-1',
      label: 'On device',
      kind: AssistantKind.local,
    );
    final harness = await Harness.create(
      assistants: [assistant],
      localRuntime: runtime,
    );
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: const Size(420, 1400),
    );
    return (harness, runtime);
  }

  testWidgets('a start names its stage and the newest server line', (
    tester,
  ) async {
    final (harness, runtime) = await localDetail(tester);
    final controller = harness.model.local!;
    expect(controller.phase, LocalPhase.ready);

    final starting = controller.start();
    await tester.pump();

    expect(controller.phase, LocalPhase.starting);
    expect(find.text(l10n.localStartBooting), findsOneWidget);
    expect(find.text(l10n.localStatusStarting), findsNothing);

    // The server printed a line while booting; it belongs under the stage.
    runtime.emitLog('dsh web booting');
    await tester.pump();
    expect(find.text('dsh web booting'), findsOneWidget);

    runtime.finishStart();
    await starting;
    await tester.pump();
    expect(find.text(l10n.localStatusRunning), findsWidgets);
    expect(find.text('dsh web booting'), findsNothing);
  });

  testWidgets('a first step reads as preparing before the server exists', (
    tester,
  ) async {
    final (harness, runtime) = await localDetail(tester, reportBooting: false);
    final controller = harness.model.local!;

    unawaited(controller.start());
    expect(controller.startStage, LocalStartStage.preparing);
    await tester.pump();
    expect(find.text(l10n.localStartPreparing), findsOneWidget);

    runtime.reportStage(LocalStartStage.booting);
    await tester.pump();
    expect(find.text(l10n.localStartBooting), findsOneWidget);

    runtime.finishStart();
    await tester.pump();
    expect(controller.phase, LocalPhase.running);
  });
}
