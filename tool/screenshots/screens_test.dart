// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

/// Renders the app's screens to PNG files for the README.
///
/// ```sh
/// flutter test tool/screenshots/screens_test.dart
/// ```
///
/// The screenshots use a fake tunnel and a made-up book, so they show the real
/// widgets without a network, a server or a device. CI runs this and uploads
/// the images; they are committed under `docs/screenshots/`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/state/app_model.dart';
import 'package:easy_dsh/src/ui/detail/server_detail_screen.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/fake_session.dart';
import '../../test/support/memory_store.dart';

const String _output = 'docs/screenshots';
final GlobalKey _shot = GlobalKey();
final AppLocalizations _l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  setUpAll(() async {
    await _loadFonts().timeout(const Duration(minutes: 1));
    await Directory(_output).create(recursive: true);
  });

  testWidgets(
    'home, dark, two servers with one live',
    timeout: const Timeout(Duration(minutes: 2)),
    (tester) async {
      final built = await _book(
        tester,
        dark: true,
        size: const Size(1280, 820),
        servers: [
          _server(id: 'a'),
          _server(id: 'b', label: 'Travel laptop', lastOpened: true),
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
      final server = _server(id: 'b', label: 'Travel laptop', lastOpened: true);
      final built = await _book(
        tester,
        dark: true,
        size: const Size(430, 940),
        servers: [server],
        live: const _Live(
          direct: false,
          latency: Duration(milliseconds: 84),
          relayPing: Duration(milliseconds: 61),
          probes: 42,
        ),
        home: ServerDetailScreen(server: server),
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
      await tester.enterText(find.byType(TextField).first, _server().address);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.widgetWithText(FilledButton, _l10n.addAndConnect));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'add-server.png');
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

SavedServer _server({
  String id = 'demo',
  String label = 'Studio Mac mini',
  bool lastOpened = false,
}) => SavedServer(
  id: id,
  label: label,
  address: 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d',
  privateKey: 'priv-demo-$id',
  publicKey: 'nodekey:9f2c41ab77de03c5e8b6a1d4f70c928e5b3a6d1c8f4e2a7b',
  createdAt: DateTime.utc(2026, 10),
  lastOpenedAt: lastOpened ? DateTime.utc(2026, 11, 20) : null,
);

/// The state a screenshot should show for the live server.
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
      final jitter = index % 4 == 0 ? 2 : 0;
      session.reportPath(
        direct: direct,
        latency: latency + Duration(milliseconds: jitter),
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
  List<SavedServer> servers = const [],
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
  final model = AppModel(
    library: ServerLibrary(
      store: MemoryStore(
        servers.isEmpty
            ? null
            : jsonEncode(
                ServerBook(
                  servers: servers,
                  selectedId: servers.first.id,
                ).toJson(),
              ),
      ),
      generator: () => (privateKey: 'priv-demo', publicKey: 'nodekey:demo'),
      idGenerator: () => 'demo',
    ),
    sessions: tunnel.call,
    openLink: (uri) async => true,
    inspector: (address) => const AddressInfo(
      publicKey: 'nodekey:9f2c41ab77de03c5e8b6a1d4f70c928e5b3a6d1c8f4e2a7b',
      regionId: 0,
      hasPresharedKey: false,
      selfContained: true,
    ),
  );
  await model.init();
  if (servers.isNotEmpty && live != null) {
    final target = servers.firstWhere(
      (server) => server.lastOpenedAt != null,
      orElse: () => servers.first,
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

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary =
      _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  // Rasterizing waits on the engine's raster thread, which only runs outside
  // the fake-async zone a widget test normally lives in.
  final bytes = (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
  expect(bytes.length, greaterThan(10 * 1024), reason: 'blank screenshot');
  expect(bytes.sublist(1, 4), equals(<int>[0x50, 0x4E, 0x47]));
  await File('$_output/$name').writeAsBytes(bytes);
}

final class _Built {
  _Built(this.model);

  final AppModel model;

  void dispose() => model.dispose();
}
