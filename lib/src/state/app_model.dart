// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/foundation.dart';

import '../platform/link_opener.dart';

/// Builds the driver for one attempt at one server. The app uses a real
/// [TunnelSession]; tests use a fake that pushes statuses into streams.
typedef SessionDriverFactory = SessionDriver Function(SavedServer server);

/// Reads an address's public metadata. The app uses the library's local
/// parser; tests answer without one.
typedef AddressInspector = AddressInfo Function(String address);

/// The app's single source of state: the saved servers, the one live session,
/// its probes, and the intents the screens send to it.
final class AppModel extends ChangeNotifier {
  /// Creates the model over a loaded or loadable [library].
  AppModel({
    required this._library,
    required this._sessions,
    this._openLink = openInSystemBrowser,
    AddressInspector? inspector,
  }) : _inspector = inspector ?? describeAddress;

  final ServerLibrary _library;
  final SessionDriverFactory _sessions;
  final LinkOpener _openLink;
  final AddressInspector _inspector;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  final Map<String, AddressInfo> _addresses = {};
  final List<TunnelPath> _pathHistory = [];
  final List<Duration> _latencyHistory = [];

  static const int _historyLimit = 60;

  bool _loading = true;
  BookFormatException? _loadError;
  SessionDriver? _session;
  String? _sessionServerId;
  SessionStatus _status = const SessionStatus(phase: SessionPhase.idle);
  TunnelPath? _path;
  Duration? _relayPing;
  bool _busy = false;
  bool _disposed = false;

  /// The saved servers.
  ServerBook get book => _library.book;

  /// Whether the stored book has been read yet.
  bool get loading => _loading;

  /// A damaged store, for the reset screen.
  BookFormatException? get loadError => _loadError;

  /// The server whose session is being shown, if any.
  SavedServer? get sessionServer {
    final id = _sessionServerId;
    return id == null ? null : book.byId(id);
  }

  /// What the instrument shows.
  SessionStatus get status => _status;

  /// Where the session is.
  SessionPhase get phase => _status.phase;

  /// Whether the tunnel is up.
  bool get isOnline => _status.isOnline;

  /// The URL the harness is reachable at, once online.
  Uri? get localUri => _status.localUri;

  /// The latest accepted probe.
  TunnelPath? get path => _path;

  /// The last probes, oldest first, for the sparkline.
  List<Duration> get latencyHistory => List.unmodifiable(_latencyHistory);

  /// The latest relay round-trip time, while relayed.
  Duration? get relayPing => _relayPing;

  /// Whether a connect or a disconnect is in flight from the UI's point of
  /// view.
  bool get busy => _busy;

  /// The server selected in the two-pane layout.
  SavedServer? get selectedServer => book.selected;

  /// Reads the stored book. Call once after construction.
  Future<void> init() async {
    try {
      await _library.load();
    } on BookFormatException catch (error) {
      _loadError = error;
    }
    _loading = false;
    _notify();
  }

  /// Replaces the stored book with an empty one after a reset.
  Future<void> resetBook() async {
    await _library.replaceAll(ServerBook.empty);
    _loadError = null;
    _addresses.clear();
    _notify();
  }

  /// Reads an address's metadata, e.g. to validate it before saving.
  ///
  /// Throws [TunnelOpenException] when the address is not usable.
  AddressInfo inspect(String address) => _inspector(address);

  /// The cached metadata of [server]'s address, or null when it cannot be
  /// read on this build.
  AddressInfo? addressInfoFor(SavedServer server) {
    final cached = _addresses[server.id];
    if (cached != null) return cached;
    try {
      final info = _inspector(server.address);
      _addresses[server.id] = info;
      return info;
    } on Object {
      return null;
    }
  }

  /// Adds a server with a fresh client key and notifies.
  Future<SavedServer> addServer({
    required String address,
    required String label,
    int tunnelPort = defaultTunnelPort,
    int forwardedPort = defaultForwardedPort,
  }) async {
    final server = await _library.addServer(
      address: address,
      label: label,
      tunnelPort: tunnelPort,
      forwardedPort: forwardedPort,
    );
    await _library.selectServer(server.id);
    _notify();
    return server;
  }

  /// Renames [server]; empty names are ignored.
  Future<void> renameServer(SavedServer server, String label) async {
    final trimmed = label.trim();
    if (trimmed.isEmpty || trimmed == server.label) return;
    await _library.updateServer(server.copyWith(label: trimmed));
    _notify();
  }

  /// Changes the two ports of [server].
  Future<void> updatePorts(
    SavedServer server, {
    required int tunnelPort,
    required int forwardedPort,
  }) async {
    await _library.updateServer(
      server.copyWith(tunnelPort: tunnelPort, forwardedPort: forwardedPort),
    );
    _notify();
  }

  /// Marks [server] as the selected one in the two-pane layout.
  Future<void> selectServer(SavedServer? server) async {
    await _library.selectServer(server?.id);
    _notify();
  }

  /// Deletes [server], disconnecting first when it is the live one.
  Future<void> removeServer(SavedServer server) async {
    if (_sessionServerId == server.id) await disconnect();
    await _library.removeServer(server.id);
    _addresses.remove(server.id);
    _notify();
  }

  /// Starts a session to [server], replacing any current one.
  Future<void> connect(SavedServer server) async {
    if (_busy) return;
    _busy = true;
    try {
      await _stopSession();
      _sessionServerId = server.id;
      _path = null;
      _relayPing = null;
      _pathHistory.clear();
      _latencyHistory.clear();
      _status = const SessionStatus(phase: SessionPhase.connecting);
      await _library.selectServer(server.id);
      final session = _sessions(server);
      _session = session;
      _subscriptions
        ..add(session.statuses.listen(_onStatus))
        ..add(session.paths.listen(_onPath))
        ..add(session.relayPings.listen(_onRelayPing));
      _notify();
      await session.start();
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Stops the live session, if any.
  Future<void> disconnect() async {
    if (_busy) return;
    _busy = true;
    try {
      await _stopSession();
      _sessionServerId = null;
      _status = const SessionStatus(phase: SessionPhase.idle);
      _path = null;
      _relayPing = null;
      _pathHistory.clear();
      _latencyHistory.clear();
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Retries the live server after a failure.
  Future<void> retry() async {
    final server = sessionServer;
    if (server == null) return;
    await connect(server);
  }

  /// Opens [localUri] in the system browser; false when there is no tunnel.
  Future<bool> openExternally() async {
    final uri = localUri;
    if (uri == null) return false;
    return _openLink(uri);
  }

  void _onStatus(SessionStatus status) {
    _status = status;
    if (status.phase == SessionPhase.online) {
      final id = _sessionServerId;
      if (id != null) unawaited(_library.touchServer(id));
    }
    _notify();
  }

  void _onPath(TunnelPath path) {
    _path = path;
    _pathHistory.add(path);
    _latencyHistory.add(path.latency);
    if (_pathHistory.length > _historyLimit) _pathHistory.removeAt(0);
    if (_latencyHistory.length > _historyLimit) _latencyHistory.removeAt(0);
    _notify();
  }

  void _onRelayPing(Duration latency) {
    _relayPing = latency;
    _notify();
  }

  Future<void> _stopSession() async {
    final subscriptions = List<StreamSubscription<Object?>>.of(_subscriptions);
    _subscriptions.clear();
    // Detaching listeners is synchronous; the cleanup futures a stream hands
    // back are not load-bearing once the session itself is stopped below, so
    // they must not hold the next session up.
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    final session = _session;
    _session = null;
    if (session != null) {
      try {
        await session.stop();
      } on Object {
        // The session may already be gone; nothing is left to close.
      }
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_stopSession());
    super.dispose();
  }
}
