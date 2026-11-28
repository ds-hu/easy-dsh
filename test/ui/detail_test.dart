// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/ui/detail/server_detail_screen.dart';
import 'package:easy_dsh/src/ui/trace/latency_strip.dart';
import 'package:easy_dsh/src/ui/trace/signal_trace.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  Future<Harness> online(
    WidgetTester tester, {
    bool direct = true,
    Duration latency = const Duration(milliseconds: 12),
  }) async {
    final server = testServer();
    final harness = await Harness.create(servers: [server]);
    await harness.model.connect(server);
    harness.tunnel.last
      ..becomeOnline()
      ..reportPath(direct: direct, latency: latency);
    await harness.pump(
      tester,
      home: ServerDetailScreen(server: server),
      size: const Size(420, 1300),
    );
    return harness;
  }

  testWidgets('an idle server shows the wire, the key and the facts', (
    tester,
  ) async {
    final server = testServer();
    final harness = await Harness.create(servers: [server]);
    await harness.pump(
      tester,
      home: ServerDetailScreen(server: server),
      size: const Size(420, 1300),
    );

    expect(find.byType(SignalTrace), findsOneWidget);
    expect(find.text(l10n.statusIdle), findsWidgets);
    expect(find.text(l10n.sectionKey), findsOneWidget);
    expect(find.textContaining('nodekey:'), findsWidgets);
    expect(find.text(l10n.sectionServer), findsOneWidget);
    expect(find.text(l10n.sectionPorts), findsOneWidget);
    expect(find.text('13080'), findsOneWidget);
    expect(find.text('18080'), findsOneWidget);
    expect(find.text(l10n.probeEmpty), findsOneWidget);
  });

  testWidgets('a direct path reads as connected with its figure', (
    tester,
  ) async {
    await online(tester);

    expect(find.text('12 ms · direct'), findsOneWidget);
    expect(find.text(l10n.statusOnline), findsWidgets);
    expect(find.text(l10n.openHarness), findsOneWidget);
    expect(find.byType(LatencyStrip), findsOneWidget);
  });

  testWidgets('a relayed path is drawn as a detour', (tester) async {
    await online(
      tester,
      direct: false,
      latency: const Duration(milliseconds: 84),
    );

    expect(find.text('84 ms · relay HKG'), findsOneWidget);
    expect(find.textContaining('HKG'), findsWidgets);
  });

  testWidgets('probes accumulate into the strip', (tester) async {
    final server = testServer();
    final harness = await Harness.create(servers: [server]);
    await harness.model.connect(server);
    harness.tunnel.last.becomeOnline();
    for (var index = 0; index < 5; index++) {
      harness.tunnel.last.reportPath(
        latency: Duration(milliseconds: 10 + index * 3),
      );
    }
    await harness.pump(
      tester,
      home: ServerDetailScreen(server: server),
      size: const Size(420, 1300),
    );
    expect(find.byType(LatencyStrip), findsOneWidget);
    expect(find.text(l10n.probesOverTime(5)), findsOneWidget);
    expect(harness.model.latencyHistory, hasLength(5));
  });

  testWidgets('a failure is explained and retryable', (tester) async {
    final server = testServer();
    final harness = await Harness.create(servers: [server]);
    await harness.model.connect(server);
    harness.tunnel.last.fail(
      SessionFailure.relayUnreachable,
      detail: 'dial udp 203.0.113.9:3478: i/o timeout',
    );
    await harness.pump(
      tester,
      home: ServerDetailScreen(server: server),
      size: const Size(420, 1300),
    );

    expect(find.text(l10n.failureRelay), findsOneWidget);
    expect(find.text(l10n.retry), findsOneWidget);

    await tester.tap(find.text(l10n.failureDetailLabel));
    await tester.pumpAndSettle();
    expect(find.textContaining('i/o timeout'), findsOneWidget);

    expect(harness.model.sessionServer?.id, server.id);
    final retry = find.widgetWithText(FilledButton, l10n.retry);
    expect(tester.widget<FilledButton>(retry).onPressed, isNotNull);
    await tester.tap(retry);
    await tester.pump();
    expect(harness.model.busy, isTrue, reason: 'tap must reach retry');
    final first = harness.tunnel.sessions.first;
    expect(first.stopped, isTrue, reason: 'stop must have been called');
    expect(harness.store.writes, 2, reason: 'selectServer must have run');
    await settle(tester);
    expect(harness.tunnel.sessions, hasLength(2));
  });

  testWidgets('renaming from the menu changes the page', (tester) async {
    final server = testServer(label: 'Old name');
    final harness = await Harness.create(servers: [server]);
    await harness.pump(
      tester,
      home: ServerDetailScreen(server: server),
      size: const Size(420, 1300),
    );

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.rename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'New name');
    await tester.tap(find.widgetWithText(TextButton, l10n.save));
    await tester.pumpAndSettle();

    expect(find.text('New name'), findsWidgets);
    expect(harness.model.book.byId(server.id)?.label, 'New name');
  });

  testWidgets('deleting from the app root leaves the book empty', (
    tester,
  ) async {
    final server = testServer(label: 'Old name');
    final harness = await Harness.create(servers: [server]);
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
