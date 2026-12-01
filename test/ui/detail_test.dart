// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/ui/detail/assistant_detail_screen.dart';
import 'package:easy_dsh/src/ui/trace/latency_strip.dart';
import 'package:easy_dsh/src/ui/trace/signal_trace.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  const tall = Size(420, 1400);

  /// Opens the collapsed technical facts on the detail page. The everyday
  /// page keeps them behind "Details"; a test that asserts a key, a port or a
  /// stored token has to ask for them first.
  Future<void> openDetails(WidgetTester tester) async {
    final title = find.text(l10n.details);
    expect(title, findsOneWidget);
    await tester.ensureVisible(title);
    await tester.pump();
    await tester.tap(title);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<Harness> onlinePlugin(
    WidgetTester tester, {
    bool direct = true,
    Duration latency = const Duration(milliseconds: 12),
  }) async {
    final assistant = testAssistant();
    final harness = await Harness.create(assistants: [assistant]);
    await harness.model.connect(assistant);
    harness.tunnel.last
      ..becomeOnline()
      ..reportPath(direct: direct, latency: latency);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );
    return harness;
  }

  testWidgets(
    'an idle plugin assistant shows the wire, the key and the facts',
    (tester) async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      await harness.pump(
        tester,
        home: AssistantDetailScreen(assistant: assistant),
        size: tall,
      );

      expect(find.byType(SignalTrace), findsOneWidget);
      expect(find.text(l10n.statusIdle), findsWidgets);
      expect(find.text(l10n.sectionKey), findsOneWidget);
      // The key, the server facts and the ports are technical; the everyday
      // page only names the group.
      expect(find.textContaining('nodekey:'), findsNothing);
      expect(find.text(l10n.sectionServer), findsNothing);
      expect(find.text(l10n.sectionPorts), findsNothing);
      expect(find.text(l10n.probeEmpty), findsOneWidget);
      expect(find.text(l10n.sectionStartup), findsOneWidget);
      expect(find.text(l10n.autoOpenHelp), findsOneWidget);
      expect(find.text(l10n.sectionConnection), findsNothing);

      await openDetails(tester);
      expect(find.textContaining('nodekey:'), findsWidgets);
      expect(find.text(l10n.sectionServer), findsOneWidget);
      expect(find.text(l10n.sectionPorts), findsOneWidget);
      expect(find.text('13080'), findsOneWidget);
      expect(find.text('18080'), findsOneWidget);
    },
  );

  testWidgets('a plugin path reads as connected with its figure', (
    tester,
  ) async {
    await onlinePlugin(tester);

    expect(find.text('12 ms · direct'), findsOneWidget);
    expect(find.text(l10n.statusOnline), findsWidgets);
    expect(find.text(l10n.openHarness), findsOneWidget);
    expect(find.byType(LatencyStrip), findsOneWidget);
  });

  testWidgets('a relayed plugin path is drawn as a detour', (tester) async {
    await onlinePlugin(
      tester,
      direct: false,
      latency: const Duration(milliseconds: 84),
    );

    expect(find.text('84 ms · relay HKG'), findsOneWidget);
    expect(find.textContaining('HKG'), findsWidgets);
  });

  testWidgets('probes accumulate into the strip', (tester) async {
    final assistant = testAssistant();
    final harness = await Harness.create(assistants: [assistant]);
    await harness.model.connect(assistant);
    harness.tunnel.last.becomeOnline();
    for (var index = 0; index < 5; index++) {
      harness.tunnel.last.reportPath(
        latency: Duration(milliseconds: 10 + index * 3),
      );
    }
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );
    expect(find.byType(LatencyStrip), findsOneWidget);
    expect(find.text(l10n.probesOverTime(5)), findsOneWidget);
    expect(harness.model.latencyHistory, hasLength(5));
  });

  testWidgets('a plugin failure is explained and retryable', (tester) async {
    final assistant = testAssistant();
    final harness = await Harness.create(assistants: [assistant]);
    await harness.model.connect(assistant);
    harness.tunnel.last.fail(
      SessionFailure.relayUnreachable,
      detail: 'dial udp 203.0.113.9:3478: i/o timeout',
    );
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    expect(find.text(l10n.failureRelay), findsOneWidget);
    expect(find.text(l10n.retry), findsOneWidget);

    await tester.tap(find.text(l10n.failureDetailLabel));
    await tester.pumpAndSettle();
    expect(find.textContaining('i/o timeout'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.retry));
    await settle(tester);
    expect(harness.tunnel.sessions, hasLength(2));
    expect(harness.tunnel.last.started, isTrue);
  });

  testWidgets('a direct assistant shows its connection, token masked', (
    tester,
  ) async {
    const token = 'tok-abcdef123456';
    final assistant = testAssistant(
      kind: AssistantKind.direct,
      origin: Uri.parse('http://192.168.1.20:3080'),
      token: token,
    );
    final harness = await Harness.create(assistants: [assistant]);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    expect(find.byType(SignalTrace), findsOneWidget);
    expect(find.text(l10n.sectionConnection), findsOneWidget);
    expect(find.text(l10n.directEditOrigin), findsNothing);
    expect(find.text(maskedToken(token)), findsNothing);
    expect(find.text(l10n.sectionKey), findsNothing);
    expect(find.text(l10n.sectionPorts), findsNothing);

    await openDetails(tester);
    expect(find.text(l10n.sectionConnection), findsNWidgets(2));
    expect(find.text(l10n.directEditOrigin), findsOneWidget);
    expect(find.text('192.168.1.20:3080'), findsWidgets);
    expect(find.text(l10n.directEditToken), findsOneWidget);
    expect(find.text(maskedToken(token)), findsOneWidget);
    expect(find.text(l10n.valueStored), findsOneWidget);
    expect(find.text(token), findsNothing);
  });

  testWidgets('a direct path comes online from the probe', (tester) async {
    final assistant = testAssistant(kind: AssistantKind.direct);
    final harness = await Harness.create(assistants: [assistant]);
    await harness.model.connect(assistant);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    expect(find.text('12 ms · direct'), findsOneWidget);
    expect(find.text(l10n.openHarness), findsOneWidget);
    expect(find.byType(LatencyStrip), findsOneWidget);

    // The direct session keeps a probe loop alive; end it with the test.
    await harness.model.disconnect();
    await tester.pump();
  });

  testWidgets('a direct failure points at the server help', (tester) async {
    final assistant = testAssistant(kind: AssistantKind.direct);
    final harness = await Harness.create(
      assistants: [assistant],
      directProbe: (address) async => const DirectProbeResult(
        reachable: false,
        isHarness: false,
        latency: Duration(milliseconds: 500),
        failure: DirectProbeFailure.tlsRejected,
      ),
    );
    await harness.model.connect(assistant);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    expect(find.text(l10n.failureTls), findsOneWidget);
    expect(find.text(l10n.directServerHelp), findsOneWidget);
    expect(find.text(l10n.retry), findsOneWidget);
  });

  testWidgets('the local assistant hides the tunnel key and offers setup', (
    tester,
  ) async {
    final assistant = testAssistant(
      label: 'This device',
      kind: AssistantKind.local,
    );
    final harness = await Harness.create(assistants: [assistant]);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    expect(find.text(l10n.localNotInstalledNote), findsOneWidget);
    expect(find.widgetWithText(FilledButton, l10n.localSetup), findsOneWidget);
    expect(find.text(l10n.manageLocal), findsOneWidget);
    expect(find.text(l10n.kindLocal), findsNothing);
    expect(find.text(l10n.sectionKey), findsNothing);
    expect(find.byType(SignalTrace), findsOneWidget);
    expect(find.text(l10n.sectionStartup), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('the auto-open switch is exclusive across assistants', (
    tester,
  ) async {
    final a = testAssistant(id: 'a', label: 'Home');
    final b = testAssistant(id: 'b', label: 'Study');
    final harness = await Harness.create(assistants: [a, b]);
    await harness.pump(tester, size: const Size(1280, 1400));

    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(harness.model.book.byId('a')?.autoOpen, isTrue);

    await tester.tap(find.text('Study'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(harness.model.book.byId('a')?.autoOpen, isFalse);
    expect(harness.model.book.byId('b')?.autoOpen, isTrue);
  });

  testWidgets('renaming from the menu changes the page', (tester) async {
    final assistant = testAssistant(label: 'Old name');
    final harness = await Harness.create(assistants: [assistant]);
    await harness.pump(
      tester,
      home: AssistantDetailScreen(assistant: assistant),
      size: tall,
    );

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.rename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'New name');
    await tester.tap(find.widgetWithText(TextButton, l10n.save));
    await tester.pumpAndSettle();

    expect(find.text('New name'), findsWidgets);
    expect(harness.model.book.byId(assistant.id)?.label, 'New name');
  });

  testWidgets('deleting from the app root leaves the book empty', (
    tester,
  ) async {
    final assistant = testAssistant(label: 'Old name');
    final harness = await Harness.create(assistants: [assistant]);
    await harness.pump(tester, size: const Size(420, 1000));

    await tester.tap(find.text('Old name'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sectionKey), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, l10n.deleteConfirm));
    await tester.pumpAndSettle();

    expect(harness.model.book.isEmpty, isTrue);
    expect(find.text(l10n.emptyTitle), findsOneWidget);
  });
}
