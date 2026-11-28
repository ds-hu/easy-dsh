// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/platform/link_opener.dart';
import 'src/state/app_model.dart';
import 'src/storage/file_book_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await FileBookStore.open();
  final model = AppModel(
    library: ServerLibrary(store: store),
    sessions: _openSession,
    openLink: openInSystemBrowser,
  );
  await model.init();
  runApp(EasyDshApp(model: model));
}

SessionDriver _openSession(SavedServer server) =>
    TunnelSession(server: server, clientFactory: LiveTunnelClient.open);
