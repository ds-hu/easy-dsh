// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/connect/io_probe.dart';
import 'src/local/runtime_factory.dart';
import 'src/platform/link_opener.dart';
import 'src/state/app_model.dart';
import 'src/storage/appearance_store.dart';
import 'src/storage/file_book_store.dart';
import 'src/update/release_client.dart';
import 'src/update/update_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await FileBookStore.open();
  final appearanceStore = await FileAppearanceStore.open();
  final model = AppModel(
    library: AssistantLibrary(store: store),
    pluginSessions: _openSession,
    directProbe: _probeDirect,
    localRuntime: createLocalRuntime,
    appearanceStore: appearanceStore,
  );
  await model.init();
  final update = UpdateController(
    fetchRelease: fetchReleaseDocument,
    openLink: openInSystemBrowser,
  );
  runApp(EasyDshApp(model: model, update: update));
  // The one network call the app makes on its own: a version check, after the
  // first frame is scheduled. A failure stays inside the About page's update
  // group until the user opens it.
  unawaited(update.check());
}

SessionDriver _openSession(PluginLink link) =>
    TunnelSession(link: link, clientFactory: LiveTunnelClient.open);

Future<DirectProbeResult> _probeDirect(DirectAddress address) =>
    DirectProbe(transport: const IoDirectProbeTransport()).check(address);
