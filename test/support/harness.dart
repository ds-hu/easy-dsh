// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/src/state/app_model.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_session.dart';
import 'memory_store.dart';

/// A test server with a deterministic identity.
SavedServer testServer({
  String id = 'srv-1',
  String label = 'Study Mac',
  String address = 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f',
  int tunnelPort = defaultTunnelPort,
  int forwardedPort = defaultForwardedPort,
  DateTime? lastOpenedAt,
}) => SavedServer(
  id: id,
  label: label,
  address: address,
  privateKey: 'priv-$id',
  publicKey: 'nodekey:${id.padRight(32, '0')}',
  tunnelPort: tunnelPort,
  forwardedPort: forwardedPort,
  createdAt: DateTime.utc(2026, 1, 1),
  lastOpenedAt: lastOpenedAt,
);

/// One wired-up app: model, store, tunnel and the links it opened.
final class Harness {
  Harness._(this.model, this.store, this.tunnel, this.opened);

  /// Builds a harness over [servers] (or a raw stored document).
  static Future<Harness> create({
    List<SavedServer> servers = const [],
    String? stored,
    bool damaged = false,
    bool answerInspect = true,
    String inspectKey =
        'nodekey:ffffffffffffffffffffffffffffffffffffffffffffffff',
  }) async {
    final json = damaged
        ? '{not json'
        : stored ??
              (servers.isEmpty
                  ? null
                  : _encode(
                      ServerBook(
                        servers: servers,
                        selectedId: servers.first.id,
                      ),
                    ));
    final store = MemoryStore(json);
    final tunnel = FakeTunnel();
    final opened = <Uri>[];
    final model = AppModel(
      library: ServerLibrary(
        store: store,
        generator: () => (privateKey: 'priv-new', publicKey: 'nodekey:new'),
        idGenerator: () => 'srv-${store.writes + 1}',
        clock: () => DateTime.utc(2026, 6, 1),
      ),
      sessions: tunnel.call,
      openLink: (uri) async {
        opened.add(uri);
        return true;
      },
      inspector: (address) => answerInspect
          ? AddressInfo(
              publicKey: inspectKey,
              regionId: 0,
              hasPresharedKey: false,
              selfContained: true,
            )
          : throw const TunnelOpenException(
              SessionFailure.addressRejected,
              'not an address',
            ),
    );
    await model.init();
    return Harness._(model, store, tunnel, opened);
  }

  /// The app state.
  final AppModel model;

  /// Where the book is stored.
  final MemoryStore store;

  /// The sessions the app started.
  final FakeTunnel tunnel;

  /// Links the app asked the platform to open.
  final List<Uri> opened;

  /// Pumps the app with this harness.
  Future<void> pump(
    WidgetTester tester, {
    Widget? home,
    Size size = const Size(400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EasyDshApp(model: model, home: home));
    await settle(tester);
  }
}

String _encode(ServerBook book) => jsonEncode(book.toJson());

/// Advances past route transitions and one-shot animations. `pumpAndSettle`
/// cannot be used once a session is live: the wire and its dot breathe on
/// purpose, so frames never stop being scheduled.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 350));
}
