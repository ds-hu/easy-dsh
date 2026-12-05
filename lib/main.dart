// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/background/background_run.dart';
import 'src/background/background_run_platform.dart';
import 'src/background/background_run_store.dart';
import 'src/connect/io_probe.dart';
import 'src/downloads/download_scope.dart';
import 'src/downloads/harness_downloads.dart';
import 'src/downloads/platform_download_sink.dart';
import 'src/local/runtime_factory.dart';
import 'src/local/server_record.dart';
import 'src/platform/link_opener.dart';
import 'src/state/app_model.dart';
import 'src/storage/appearance_store.dart';
import 'src/storage/file_book_store.dart';
import 'src/storage/update_skip_store.dart';
import 'src/update/release_client.dart';
import 'src/update/update_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await FileBookStore.open();
  final appearanceStore = await FileAppearanceStore.open();
  // The background-running choice is a device preference (one file read) and
  // its platform status is one channel call: reading it before the model lets
  // the local screens show the truth on their first frame.
  final background = BackgroundRunController(
    platform: ChannelBackgroundRunPlatform(),
    store: await FileBackgroundRunStore.open(),
  );
  await background.init();
  // Remembers a local `dsh web` across an engine restart (Android's background
  // running keeps it alive when the task is swiped away).
  final localServerRecords = await FileLocalServerRecordStore.open();
  final model = AppModel(
    library: AssistantLibrary(store: store),
    pluginSessions: _openSession,
    directProbe: _probeDirect,
    localRuntime: createLocalRuntime,
    localServerRecords: localServerRecords,
    background: background,
    appearanceStore: appearanceStore,
  );
  await model.init();
  final update = UpdateController(
    fetchRelease: fetchReleaseDocument,
    openLink: openInSystemBrowser,
    skipStore: await FileUpdateSkipStore.open(),
  );
  // The Harness page saves its downloads itself: the page's blob URLs and
  // anchors never reach a browser download manager inside a WebView. One
  // controller lives as long as the app because the page it serves outlives
  // visits to the Harness screen.
  final downloads = HarnessDownloadController(sink: platformDownloadSink());
  runApp(
    DownloadScope(
      controller: downloads,
      child: EasyDshApp(model: model, update: update),
    ),
  );
  // The one network call the app makes on its own: a version check, after the
  // first frame is scheduled. A newer release opens the update prompt; a
  // failure stays inside the Settings page's update group until it is opened.
  unawaited(update.check(prompt: true));
}

SessionDriver _openSession(PluginLink link) =>
    TunnelSession(link: link, clientFactory: LiveTunnelClient.open);

Future<DirectProbeResult> _probeDirect(DirectAddress address) =>
    DirectProbe(transport: const IoDirectProbeTransport()).check(address);
