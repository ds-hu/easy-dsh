// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/theme/tokens.dart';
import 'package:easy_dsh/src/ui/format.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('empty book offers the local and remote ways in', (tester) async {
    final harness = await Harness.create();
    await harness.pump(tester);
    expect(find.text(l10n.emptyTitle), findsOneWidget);
    expect(find.text(l10n.emptyBody), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(l10n.addTitle),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.addBody), findsOneWidget);
    expect(find.text(l10n.addLocal), findsOneWidget);
    expect(find.text(l10n.addRemote), findsOneWidget);

    await tester.tap(find.text(l10n.addRemote));
    await tester.pumpAndSettle();
    expect(find.text(l10n.addViaPlugin), findsOneWidget);
    expect(find.text(l10n.addDirect), findsOneWidget);
    expect(find.text(l10n.addViaPluginBody), findsOneWidget);

    await tester.tap(find.text(l10n.back));
    await tester.pumpAndSettle();
    expect(find.text(l10n.addLocal), findsOneWidget);
    expect(find.text(l10n.keyTitle), findsNothing);
  });

  testWidgets('adding a direct assistant through the form lists it', (
    tester,
  ) async {
    const token = 'tok-abcdef123456';
    final harness = await Harness.create();
    await harness.pump(tester, size: const Size(420, 1000));

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addRemote));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addDirect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.directTitle), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'http://192.168.1.20:3080/?token=$token',
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text(l10n.directFound('12 ms')), findsOneWidget);
    expect(find.text(l10n.directTokenStored), findsOneWidget);
    expect(find.text(maskedToken(token)), findsOneWidget);
    expect(find.text(token), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, l10n.directAdd));
    await settle(tester);

    final added = harness.model.book.assistants.single;
    expect(added.kind, AssistantKind.direct);
    expect(added.label, '192.168.1.20');
    expect(added.direct?.token, token);
    expect(harness.model.sessionAssistant?.id, added.id);
    expect(find.text('192.168.1.20'), findsWidgets);

    // The direct session keeps a probe loop alive; end it with the test.
    await harness.model.disconnect();
    await tester.pump();
  });

  testWidgets('a direct URL without a token is saved with a warning', (
    tester,
  ) async {
    final harness = await Harness.create();
    await harness.pump(tester, size: const Size(420, 1000));

    await tester.tap(find.widgetWithText(FilledButton, l10n.addServer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addRemote));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.addDirect));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'study-mac.local:3080',
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text(l10n.directTokenMissing), findsOneWidget);
    expect(find.text(l10n.directFound('12 ms')), findsOneWidget);
  });

  testWidgets('list rows carry the mode, the address and the local state', (
    tester,
  ) async {
    final plugin = testAssistant();
    final direct = testAssistant(
      id: 'direct-1',
      label: 'Desk mini',
      kind: AssistantKind.direct,
    );
    final local = testAssistant(
      id: 'local-1',
      label: 'This device',
      kind: AssistantKind.local,
    );
    final harness = await Harness.create(assistants: [plugin, direct, local]);
    await harness.pump(tester);

    expect(find.text(l10n.serversTitle), findsOneWidget);
    expect(find.text(l10n.serversSubtitle), findsOneWidget);
    expect(find.text(l10n.kindPlugin), findsOneWidget);
    expect(find.text(l10n.kindDirect), findsOneWidget);
    expect(find.text(l10n.kindLocal), findsOneWidget);
    expect(find.text(shortAddress(plugin.addressLabel)), findsOneWidget);
    expect(find.text(shortAddress('192.168.1.20:3080')), findsOneWidget);
    expect(find.text(l10n.localStatusNotInstalled), findsOneWidget);
  });

  testWidgets('wide layout selects an assistant into the instrument pane', (
    tester,
  ) async {
    final harness = await Harness.create(
      assistants: [
        testAssistant(id: 'a', label: 'Home'),
        testAssistant(
          id: 'b',
          label: 'Study',
          lastOpenedAt: DateTime.utc(2026),
        ),
      ],
    );
    await harness.pump(tester, size: const Size(1280, 900));
    expect(find.text(l10n.serversTitle), findsOneWidget);
    expect(find.text(l10n.sectionKey), findsOneWidget);

    await tester.tap(find.text('Study'));
    await tester.pumpAndSettle();
    expect(harness.model.selectedAssistant?.id, 'b');
    expect(find.text(l10n.sectionKey), findsOneWidget);
  });

  testWidgets('the auto-open assistant is opened once at launch', (
    tester,
  ) async {
    final target = testAssistant(autoOpen: true);
    final harness = await Harness.create(assistants: [target]);
    await harness.pump(tester);

    expect(find.text(target.label), findsOneWidget);
    expect(harness.model.autoOpenRequest, isNull);
    expect(harness.model.sessionAssistant?.id, target.id);
    expect(harness.model.phase, SessionPhase.connecting);
  });

  testWidgets('a damaged store offers a reset instead of failing silently', (
    tester,
  ) async {
    final harness = await Harness.create(damaged: true);
    await harness.pump(tester);
    expect(find.text(l10n.storageErrorTitle), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, l10n.resetStorage));
    await tester.pumpAndSettle();
    expect(find.text(l10n.emptyTitle), findsOneWidget);
    expect(harness.model.loadError, isNull);
  });

  testWidgets('night shift: the dark theme follows the platform', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final harness = await Harness.create();
    await harness.pump(tester);
    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(
      Theme.of(context).extension<DshColors>()?.backdrop,
      const Color(0xFF0B110F),
    );
  });
}
