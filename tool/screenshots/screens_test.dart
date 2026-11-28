// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

/// Renders the app's screens to PNG files for the README.
///
/// ```sh
/// flutter test tool/screenshots/screens_test.dart --update-goldens
/// ```
///
/// The golden comparator writes each capture next to this test as
/// `tool/screenshots/<name>.png`; CI copies them into `docs/screenshots/`.
///
/// The screenshots use a fake tunnel and a made-up book, so they show the real
/// widgets without a network, a server or a device. A committed copy lives in
/// `docs/screenshots/`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/state/app_model.dart';
import 'package:easy_dsh/src/ui/detail/assistant_detail_screen.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../test/support/fake_session.dart';
import '../../test/support/memory_store.dart';

const String _output = 'docs/screenshots';
final GlobalKey _shot = GlobalKey();
final AppLocalizations _l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  setUpAll(() async {
    await _loadFonts().timeout(const Duration(minutes: 1));
    await _loadMaterialIcons().timeout(const Duration(minutes: 1));
    await Directory(_output).create(recursive: true);
  });

  testWidgets(
    'home, dark, two assistants with one live',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final built = await _book(
        tester,
        dark: true,
        size: const Size(1280, 820),
        assistants: [
          _assistant(id: 'a', label: 'Studio Mac mini', lastOpened: true),
          _directAssistant(id: 'b', label: 'Travel laptop'),
          _assistant(id: 'c', label: 'Office PC'),
        ],
        live: const _Live(
          direct: true,
          latency: Duration(milliseconds: 12),
          probes: 6,
        ),
      );
      addTearDown(built.dispose);
      await _capture(tester, 'home-dark.png');
    },
  );

  testWidgets(
    'detail, dark, relayed path',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final assistant = _assistant(
        id: 'b',
        label: 'Travel laptop',
        lastOpened: true,
      );
      final built = await _book(
        tester,
        dark: true,
        size: const Size(430, 940),
        assistants: [assistant],
        live: const _Live(
          direct: false,
          latency: Duration(milliseconds: 84),
          relayPing: Duration(milliseconds: 61),
          probes: 42,
        ),
        home: AssistantDetailScreen(assistant: assistant),
      );
      addTearDown(built.dispose);
      await _capture(tester, 'detail-relayed.png');
    },
  );

  testWidgets(
    'add sheet, dark, the device key',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final built = await _book(tester, dark: true, size: const Size(430, 940));
      addTearDown(built.dispose);
      await tester.tap(find.widgetWithText(FilledButton, _l10n.addServer));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(_l10n.addRemote));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(_l10n.addViaPlugin));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(
        find.byType(TextField).first,
        _assistant().plugin!.address,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.widgetWithText(FilledButton, _l10n.addAndConnect));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'add-server.png');
    },
  );

  testWidgets(
    'add sheet, dark, where the assistant runs',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final built = await _book(tester, dark: true, size: const Size(430, 940));
      addTearDown(built.dispose);
      await tester.tap(find.widgetWithText(FilledButton, _l10n.addServer));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'add-choose.png');
    },
  );

  testWidgets(
    'empty book, light',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final built = await _book(
        tester,
        dark: false,
        size: const Size(430, 940),
      );
      addTearDown(built.dispose);
      await _capture(tester, 'empty-light.png');
    },
  );
}

/// Material's icon font ships with the SDK rather than with the app, and a
/// widget test only draws it if it is loaded by hand. Without this every
/// copy button and back arrow renders as the missing-glyph box.
Future<void> _loadMaterialIcons() async {
  final candidates = <File>[
    if (Platform.environment['FLUTTER_ROOT'] case final root?)
      File(
        p.join(
          root,
          'bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ),
      ),
    File(
      p.join(
        File(Platform.resolvedExecutable).parent.path,
        '../../material_fonts/MaterialIcons-Regular.otf',
      ),
    ),
    File(
      p.join(
        File(Platform.resolvedExecutable).parent.path,
        '../../../material_fonts/MaterialIcons-Regular.otf',
      ),
    ),
  ];
  final font = candidates.cast<File?>().firstWhere(
    (candidate) => candidate!.existsSync(),
    orElse: () => null,
  );
  if (font == null) {
    throw StateError(
      'MaterialIcons-Regular.otf not found near ${Platform.resolvedExecutable}',
    );
  }
  final bytes = ByteData.sublistView(font.readAsBytesSync());
  await (FontLoader(
    'MaterialIcons',
  )..addFont(Future<ByteData>.value(bytes))).load();
}

Future<void> _loadFonts() async {
  const files = {
    'PlexSans': [
      'IBMPlexSans-Regular.ttf',
      'IBMPlexSans-Medium.ttf',
      'IBMPlexSans-SemiBold.ttf',
    ],
    'PlexMono': ['IBMPlexMono-Regular.ttf', 'IBMPlexMono-Medium.ttf'],
  };
  for (final entry in files.entries) {
    final loader = FontLoader(entry.key);
    for (final file in entry.value) {
      loader.addFont(rootBundle.load('assets/fonts/$file'));
    }
    await loader.load();
  }
}

DshAssistant _directAssistant({
  String id = 'direct',
  String label = 'Travel laptop',
}) => DshAssistant(
  id: id,
  label: label,
  kind: AssistantKind.direct,
  createdAt: DateTime.utc(2026, 10),
  direct: DirectLink(
    origin: Uri.parse('http://192.0.2.10:3080'),
    token: 'a1b2c3d4e5f6',
  ),
);

DshAssistant _assistant({
  String id = 'demo',
  String label = 'Studio Mac mini',
  bool lastOpened = false,
}) => DshAssistant(
  id: id,
  label: label,
  kind: AssistantKind.plugin,
  createdAt: DateTime.utc(2026, 10),
  lastOpenedAt: lastOpened ? DateTime.utc(2026, 11, 20) : null,
  plugin: PluginLink(
    address: 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d',
    privateKey: 'priv-demo-$id',
    publicKey: 'nodekey:9f2c41ab77de03c5e8b6a1d4f70c928e5b3a6d1c8f4e2a7b',
  ),
);

/// The state a screenshot should show for the live assistant.
final class _Live {
  const _Live({
    required this.direct,
    required this.latency,
    this.relayPing,
    this.probes = 1,
  });

  final bool direct;
  final Duration latency;
  final Duration? relayPing;
  final int probes;

  void drive(FakeSession session) {
    session.becomeOnline();
    for (var index = 0; index < probes; index++) {
      final wander = (math.sin(index / 2.6) * 5).round();
      session.reportPath(
        direct: direct,
        latency: latency + Duration(milliseconds: wander),
      );
    }
    final ping = relayPing;
    if (ping != null) session.reportRelayPing(ping);
  }
}

Future<_Built> _book(
  WidgetTester tester, {
  required bool dark,
  required Size size,
  List<DshAssistant> assistants = const [],
  _Live? live,
  Widget? home,
}) async {
  tester.platformDispatcher.platformBrightnessTestValue = dark
      ? Brightness.dark
      : Brightness.light;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final tunnel = FakeTunnel();
  final book = AssistantBook(
    assistants: assistants,
    selectedId: assistants.isEmpty ? null : assistants.first.id,
  );
  final model = AppModel(
    library: AssistantLibrary(
      store: MemoryStore(assistants.isEmpty ? null : jsonEncode(book.toJson())),
      generator: () => (
        privateKey: 'privkey:${'0123456789abcdef' * 4}',
        publicKey: 'nodekey:7c1e93b5a8d2406f1b7e5c9a3d86f042b9c7e1a5d3f8b6c2e9a4d7f1b3c5e8a0',
      ),
      idGenerator: () => 'demo',
    ),
    pluginSessions: tunnel.call,
    directProbe: (address) async => const DirectProbeResult(
      reachable: true,
      isHarness: true,
      latency: Duration(milliseconds: 12),
    ),
    openLink: (uri) async => true,
    inspector: (address) => const AddressInfo(
      publicKey: 'nodekey:9f2c41ab77de03c5e8b6a1d4f70c928e5b3a6d1c8f4e2a7b',
      regionId: 0,
      hasPresharedKey: false,
      selfContained: true,
    ),
  );
  await model.init();
  if (assistants.isNotEmpty && live != null) {
    final target = assistants.firstWhere(
      (assistant) => assistant.lastOpenedAt != null,
      orElse: () => assistants.first,
    );
    await model.connect(target);
    live.drive(tunnel.last);
  }

  await tester.pumpWidget(
    RepaintBoundary(
      key: _shot,
      child: EasyDshApp(model: model, home: home),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  return _Built(model);
}

Future<void> _capture(WidgetTester tester, String name) =>
    expectLater(find.byKey(_shot), matchesGoldenFile(name));

final class _Built {
  _Built(this.model);

  final AppModel model;

  void dispose() => model.dispose();
}
