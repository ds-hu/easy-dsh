// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:easy_dsh/app.dart';
import 'package:easy_dsh/src/background/background_run.dart';
import 'package:easy_dsh/src/connect/direct_session.dart';
import 'package:easy_dsh/src/local/network.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/local/server_record.dart';
import 'package:easy_dsh/src/state/app_model.dart';
import 'package:easy_dsh/src/update/update_controller.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appearance_store.dart';
import 'fake_session.dart';
import 'memory_store.dart';

/// One assistant with a deterministic identity, for model and widget tests.
DshAssistant testAssistant({
  String id = 'asst-1',
  String label = 'Study Mac',
  AssistantKind kind = AssistantKind.plugin,
  String address = 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f',
  int tunnelPort = defaultTunnelPort,
  int forwardedPort = defaultForwardedPort,
  Uri? origin,
  String? token,
  DateTime? createdAt,
  DateTime? lastOpenedAt,
  bool autoOpen = false,
}) => DshAssistant(
  id: id,
  label: label,
  kind: kind,
  createdAt: createdAt ?? DateTime.utc(2026),
  lastOpenedAt: lastOpenedAt,
  autoOpen: autoOpen,
  plugin: kind == AssistantKind.plugin
      ? PluginLink(
          address: address,
          privateKey: 'priv-$id',
          publicKey: 'nodekey:${id.padRight(32, '0')}',
          tunnelPort: tunnelPort,
          forwardedPort: forwardedPort,
        )
      : null,
  direct: kind == AssistantKind.direct
      ? DirectLink(
          origin: origin ?? Uri.parse('http://192.168.1.20:3080'),
          token: token,
        )
      : null,
  local: kind == AssistantKind.local ? const LocalLink() : null,
);

/// The book one test set up, with the wired-up model, store and fakes.
final class Harness {
  Harness._(
    this.model,
    this.store,
    this.appearance,
    this.tunnel,
    this.opened,
    this.probes,
  );

  /// The answer a fake direct probe gives unless the test asks for another.
  static const DirectProbeResult directAnswer = DirectProbeResult(
    reachable: true,
    isHarness: true,
    latency: Duration(milliseconds: 12),
  );

  /// Builds a harness over [assistants] (or a raw stored document).
  static Future<Harness> create({
    List<DshAssistant> assistants = const [],
    String? stored,
    bool damaged = false,
    Object? bookReadError,
    bool answerInspect = true,
    String inspectKey =
        'nodekey:ffffffffffffffffffffffffffffffffffffffffffffffff',
    DirectProbeCheck? directProbe,
    LocalEnvironmentRuntime? localRuntime,
    LocalServerRecordStore? localServerRecords,
    LocalServerCheck? localServerCheck,
    BackgroundRunController? background,
    MemoryAppearanceStore? appearanceStore,
  }) async {
    final book = AssistantBook(
      assistants: assistants,
      selectedId: assistants.isEmpty ? null : assistants.first.id,
      local:
          assistants.any((assistant) => assistant.kind == AssistantKind.local)
          ? LocalEnvironmentConfig.defaults()
          : null,
    );
    final json = damaged
        ? '{not json'
        : stored ?? (assistants.isEmpty ? null : jsonEncode(book.toJson()));
    final store = MemoryStore(json, bookReadError);
    final tunnel = FakeTunnel();
    final opened = <Uri>[];
    final probes = <DirectAddress>[];
    final appearance = appearanceStore ?? MemoryAppearanceStore();
    final model = AppModel(
      library: AssistantLibrary(
        store: store,
        generator: () => (privateKey: 'priv-new', publicKey: 'nodekey:new'),
        idGenerator: () => 'asst-${store.writes + 1}',
        clock: () => DateTime.utc(2026, 6),
      ),
      pluginSessions: tunnel.call,
      directProbe: (address) {
        probes.add(address);
        return (directProbe ?? _answerDirect)(address);
      },
      localRuntime: localRuntime == null ? null : () async => localRuntime,
      localServerRecords: localServerRecords,
      localServerCheck: localServerCheck,
      background: background,
      appearanceStore: appearance,
      fetchText: (uri) async =>
          throw TextFetchException(uri, 'no network in tests'),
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
    return Harness._(model, store, appearance, tunnel, opened, probes);
  }

  static Future<DirectProbeResult> _answerDirect(DirectAddress address) async =>
      directAnswer;

  /// The app state.
  final AppModel model;

  /// Where the book is stored.
  final MemoryStore store;

  /// Where the appearance preference is stored.
  final MemoryAppearanceStore appearance;

  /// The plugin sessions the app started.
  final FakeTunnel tunnel;

  /// Links the app asked the platform to open.
  final List<Uri> opened;

  /// Direct addresses the app probed, in order.
  final List<DirectAddress> probes;

  /// Pumps the app with this harness.
  Future<void> pump(
    WidgetTester tester, {
    Widget? home,
    UpdateController? update,
    Size size = const Size(400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyDshApp(model: model, update: update, home: home),
    );
    await settle(tester);
  }
}

/// Advances past route transitions and one-shot animations. `pumpAndSettle`
/// cannot be used once a session is live: the wire and its dot breathe on
/// purpose, so frames never stop being scheduled.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 350));
}
