// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh/src/connect/io_probe.dart';
import 'package:easy_dsh/src/downloads/download_sink.dart';
import 'package:easy_dsh/src/downloads/harness_downloads.dart';
import 'package:easy_dsh/src/downloads/platform_download_sink.dart';
import 'package:easy_dsh/src/state/app_model.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:easy_dsh_core/testing.dart';
import 'package:libtailcat/libtailcat.dart';
import 'package:path/path.dart' as p;

/// A book store that keeps everything in memory, so an integration run never
/// reads or writes the user's real assistant file.
final class MemoryBookStore implements BookStore {
  String? _contents;

  @override
  Future<String?> read() async => _contents;

  @override
  Future<void> write(String contents) async => _contents = contents;
}

/// Builds the app model over an in-memory store, with no tunnel started: the
/// launch tests only need a real Flutter shell and a real native library.
Future<({AppModel model, List<Uri> opened})> buildModel() async {
  final opened = <Uri>[];
  final model = AppModel(
    library: AssistantLibrary(store: MemoryBookStore()),
    pluginSessions: E2eWorld._session,
    directProbe: E2eWorld._probeDirect,
    openLink: (uri) async {
      opened.add(uri);
      return true;
    },
  );
  await model.init();
  return (model: model, opened: opened);
}

/// Everything a real tunnel needs on this machine: a local DERP relay, a
/// tailcat server, and a door that behaves like the DeepSeek Harness one.
///
/// The relay binary is built by `dart run tool/testrelay/build.dart` and
/// handed in through `EASY_DSH_TEST_RELAY`; without it there is no hermetic
/// relay and the tests that need one are skipped.
final class E2eWorld {
  E2eWorld._({
    required this.relay,
    required this.server,
    required this.door,
    required this.model,
    required this.opened,
    required this.downloads,
    required this.downloadRoot,
  });

  /// Starts the relay, the server and the door, and builds the app model over
  /// them. Returns null when no local relay was provided.
  ///
  /// [openWindow] makes the door's page open a window on load, for the e2e
  /// that proves the embedded WebView shows it in-app.
  ///
  /// [gestures] serves FakeDoor's swipe-gesture fixture instead of the plain
  /// page, for the e2e that drives the injected swipe script.
  ///
  /// [downloads] serves the download fixture instead; either way the world
  /// carries a download controller that writes under its own temporary root,
  /// never into the runner's real Downloads folder.
  static Future<E2eWorld?> start({
    bool openWindow = false,
    bool gestures = false,
    bool downloads = false,
  }) async {
    final relayPath = testRelayPath;
    if (relayPath == null) return null;
    final relay = await LocalRelay.start(relayPath);
    final downloadRoot = await Directory.systemTemp.createTemp(
      'easy_dsh_e2e_downloads',
    );
    try {
      final server = await TailcatServer.start(
        TailcatServerConfig(region: relay.region),
      );
      final door = await FakeDoor.start(
        server,
        openWindow: openWindow,
        gestures: gestures,
        downloads: downloads,
      );
      final built = await buildModel();
      final controller = HarnessDownloadController(
        sink: FileDownloadSink(
          place: DownloadPlace.downloads,
          directory: Directory(p.join(downloadRoot.path, 'downloads')),
        ),
        temporaryDirectory: () async =>
            Directory(p.join(downloadRoot.path, 'staging')),
      );
      return E2eWorld._(
        relay: relay,
        server: server,
        door: door,
        model: built.model,
        opened: built.opened,
        downloads: controller,
        downloadRoot: downloadRoot,
      );
    } on Object {
      await downloadRoot.delete(recursive: true);
      await relay.stop();
      rethrow;
    }
  }

  static SessionDriver _session(PluginLink link) => TunnelSession(
    link: link,
    clientFactory: LiveTunnelClient.open,
    connectTimeout: const Duration(minutes: 2),
    probeTimeout: const Duration(seconds: 20),
    fastProbeInterval: const Duration(milliseconds: 250),
    slowProbeInterval: const Duration(seconds: 1),
    relayPingInterval: const Duration(seconds: 2),
  );

  static Future<DirectProbeResult> _probeDirect(DirectAddress address) =>
      DirectProbe(transport: const IoDirectProbeTransport()).check(address);

  /// The local DERP relay.
  final LocalRelay relay;

  /// The tailcat server the app dials.
  final TailcatServer server;

  /// The fake remote-access door behind the server.
  final FakeDoor door;

  /// The app state, wired to the real tunnel.
  final AppModel model;

  /// The links the app asked to open.
  final List<Uri> opened;

  /// The download controller the app runs on, writing under [downloadRoot].
  final HarnessDownloadController downloads;

  /// The temporary root this world's downloads (and their staging files) use.
  final Directory downloadRoot;

  /// The folder finished downloads land in.
  Directory get downloadDirectory =>
      Directory(p.join(downloadRoot.path, 'downloads'));

  /// The address the panel would show, which the test pastes.
  String get address => server.address.reveal();

  /// Stops everything, in reverse order of construction.
  Future<void> dispose() async {
    await model.disconnect();
    await door.close();
    await server.close(drain: false);
    await relay.stop();
    await downloads.dispose();
    if (await downloadRoot.exists()) {
      await downloadRoot.delete(recursive: true);
    }
  }
}

/// Pumps until [ready] is true, or fails the test after [timeout].
///
/// A real integration run cannot use `pumpAndSettle`: the tunnel keeps working
/// while the UI idles, so the frames never settle for long enough.
Future<void> pumpUntil(
  Future<void> Function(Duration) pump,
  bool Function() ready, {
  Duration timeout = const Duration(minutes: 2),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException(reason ?? 'condition not met in time');
    }
    await pump(const Duration(milliseconds: 150));
  }
}
