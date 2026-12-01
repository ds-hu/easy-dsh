// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'errors.dart';
import 'forwarder.dart';
import 'model.dart';
import 'path.dart';
import 'tunnel.dart';

/// Where a [TunnelSession] is in its one-way life: it starts once, and a
/// failed or stopped session is replaced by a new one.
enum SessionPhase {
  /// Not started yet.
  idle,

  /// Opening the client, binding the loopback port, and waiting for the
  /// first path report.
  connecting,

  /// The tunnel answered; the browser can be pointed at [SessionStatus.localUri].
  online,

  /// Shutting down; the next phase is [idle].
  stopping,

  /// The tunnel did not come up, or went away. See [SessionStatus.failure].
  failed,
}

/// A snapshot of what the instrument shows. Immutable, so the UI can diff.
final class SessionStatus {
  /// Creates a snapshot.
  const SessionStatus({
    required this.phase,
    this.localPort,
    this.origin,
    this.launchUri,
    this.path,
    this.failure,
    this.detail,
    this.activeConnections = 0,
    this.bytesUp = 0,
    this.bytesDown = 0,
  });

  /// Where the session is.
  final SessionPhase phase;

  /// The loopback port the forwarder bound, once known.
  final int? localPort;

  /// The URL the Harness is reached at, when it is not the forwarder's
  /// loopback origin (direct and local connections set it).
  final Uri? origin;

  /// The URL to load once so the Harness can authenticate this client, when it
  /// needs a one-time token (direct and local `dsh web` print one).
  ///
  /// Never rendered and never logged: the token in it is a process credential.
  /// The WebView navigates here first; the server answers with the cookie the
  /// rest of the session rides on.
  final Uri? launchUri;

  /// The latest path report, once there is one.
  final TunnelPath? path;

  /// Why the session failed, when it did.
  final SessionFailure? failure;

  /// A short technical detail for the failure, safe to show in a disclosure.
  final String? detail;

  /// Connections currently being spliced.
  final int activeConnections;

  /// Bytes sent into the tunnel since the session started.
  final int bytesUp;

  /// Bytes received from the tunnel since the session started.
  final int bytesDown;

  /// Whether the tunnel is up.
  bool get isOnline => phase == SessionPhase.online;

  /// The URL the browser should open, once the session is online.
  Uri? get localUri {
    if (!isOnline) return null;
    final explicit = origin;
    if (explicit != null) return explicit;
    final port = localPort;
    return port == null
        ? null
        : Uri(scheme: 'http', host: '127.0.0.1', port: port);
  }

  @override
  String toString() =>
      'SessionStatus(${phase.name}'
      '${failure == null ? '' : ', ${failure!.name}'}'
      '${path == null ? '' : ', ${path!.latency.inMilliseconds}ms'}'
      '${origin == null ? '' : ', $origin'}'
      '${launchUri == null ? '' : ', launch token'}'
      '${localPort == null ? '' : ', :$localPort'})';
}

/// What the app needs from one attempt: statuses, probes and a lifetime.
/// [TunnelSession] implements it against the native library; widget tests
/// implement it with streams, so the UI can be driven through every phase
/// without a tunnel.
abstract interface class SessionDriver {
  /// Snapshots of the session, from the first [start] to [stop].
  Stream<SessionStatus> get statuses;

  /// The latest snapshot.
  SessionStatus get status;

  /// Every accepted path report, in order.
  Stream<TunnelPath> get paths;

  /// Relay round-trip times, while the path is relayed.
  Stream<Duration> get relayPings;

  /// Brings the tunnel up and points the forwarder at it.
  Future<void> start();

  /// Stops the loops, drops the tunnel and the loopback listener.
  Future<void> stop();
}

/// One attempt at a tunnel to one server: the client, the forwarder, the path
/// probes and the relay pings, with their lifetimes tied together.
final class TunnelSession implements SessionDriver {
  /// Creates a session for [link].
  TunnelSession({
    required this.link,
    required this._clientFactory,
    this.connectTimeout = const Duration(seconds: 30),
    this.probeTimeout = const Duration(seconds: 10),
    this.fastProbeInterval = const Duration(seconds: 1),
    this.slowProbeInterval = const Duration(seconds: 5),
    this.relayPingInterval = const Duration(seconds: 5),
    this.probeFailureLimit = 3,
  });

  /// The plugin link this session dials.
  final PluginLink link;

  /// How long the first path probe (which brings the tunnel up) may take.
  final Duration connectTimeout;

  /// How long one later probe may take.
  final Duration probeTimeout;

  /// Probe spacing while the path is relayed: probing nudges NAT traversal,
  /// so a new connection moves off the relay sooner.
  final Duration fastProbeInterval;

  /// Probe spacing once the path is direct.
  final Duration slowProbeInterval;

  /// Relay ping spacing while relayed.
  final Duration relayPingInterval;

  /// Consecutive probe failures that end the session.
  final int probeFailureLimit;

  final TunnelClientFactory _clientFactory;
  final StreamController<SessionStatus> _statuses =
      StreamController<SessionStatus>.broadcast();
  final StreamController<TunnelPath> _paths =
      StreamController<TunnelPath>.broadcast();
  final StreamController<Duration> _relayPings =
      StreamController<Duration>.broadcast();
  final Set<Completer<void>> _sleeps = {};

  TunnelClient? _client;
  LocalForwarder? _forwarder;
  SessionPhase _phase = SessionPhase.idle;
  SessionStatus _status = const SessionStatus(phase: SessionPhase.idle);
  TunnelPath? _path;
  int? _localPort;
  SessionFailure? _failure;
  String? _detail;
  bool _used = false;

  @override
  SessionStatus get status => _status;

  /// Snapshots, starting with the one after [start].
  @override
  Stream<SessionStatus> get statuses => _statuses.stream;

  /// Every accepted path report, in order.
  @override
  Stream<TunnelPath> get paths => _paths.stream;

  /// Relay round-trip times, while the path is relayed.
  @override
  Stream<Duration> get relayPings => _relayPings.stream;

  /// Brings the tunnel up and points the forwarder at it. Safe to call once;
  /// later calls do nothing.
  @override
  Future<void> start() async {
    if (_used) return;
    _used = true;
    _phase = SessionPhase.connecting;
    _emit();

    final TunnelClient client;
    try {
      client = _clientFactory(link);
    } on Object catch (error) {
      await _fail(error);
      return;
    }
    _client = client;

    final forwarder = LocalForwarder(
      client: client,
      targetPort: link.tunnelPort,
      preferredPort: link.forwardedPort,
    );
    try {
      _localPort = await forwarder.start();
    } on Object catch (error) {
      await _failWith(SessionFailure.localPortBusy, error);
      return;
    }
    // `stop()` may have run while the listener was binding. Its idle snapshot
    // is newer than this start, so release what this attempt opened instead of
    // adopting it into a session nobody will ever stop.
    if (_phase != SessionPhase.connecting) {
      try {
        await forwarder.stop();
      } on Object {
        // The stop already released what it could.
      }
      try {
        await client.close();
      } on Object {
        // The tunnel may already be gone.
      }
      return;
    }
    _forwarder = forwarder;
    _emit();

    final TunnelPath path;
    try {
      path = await client.probe(timeout: connectTimeout);
    } on Object catch (error) {
      await _fail(error);
      return;
    }
    if (_phase != SessionPhase.connecting) {
      await _teardown();
      return;
    }
    _path = path;
    _phase = SessionPhase.online;
    _emit();
    _paths.add(path);
    unawaited(_probeLoop());
    unawaited(_relayLoop());
  }

  /// Stops the loops, drops the tunnel and the loopback listener. The status
  /// stream ends after the final [SessionPhase.idle] snapshot.
  @override
  Future<void> stop() async {
    if (_phase == SessionPhase.stopping || _phase == SessionPhase.idle) return;
    _phase = SessionPhase.stopping;
    _emit();
    _wakeSleeps();
    await _teardown();
    _phase = SessionPhase.idle;
    _emit();
    await _closeStreams();
  }

  Future<void> _probeLoop() async {
    var failures = 0;
    while (_phase == SessionPhase.online) {
      await _sleep(
        _path?.direct ?? false ? slowProbeInterval : fastProbeInterval,
      );
      if (_phase != SessionPhase.online) return;
      try {
        final path = await _client!.probe(timeout: probeTimeout);
        if (_phase != SessionPhase.online) return;
        failures = 0;
        _path = path;
        _paths.add(path);
        _emit();
      } on Object catch (error) {
        failures++;
        if (failures >= probeFailureLimit) {
          await _fail(error);
          return;
        }
      }
    }
  }

  Future<void> _relayLoop() async {
    while (_phase == SessionPhase.online) {
      await _sleep(relayPingInterval);
      if (_phase != SessionPhase.online) return;
      if (_path?.direct ?? true) continue;
      try {
        final latency = await _client!.relayPing(timeout: probeTimeout);
        if (_phase == SessionPhase.online) _relayPings.add(latency);
      } on Object {
        // The probe loop owns failure detection; a ping can just be missed.
      }
    }
  }

  /// Ends the attempt, then reports it: a `failed` snapshot always means the
  /// forwarder is unbound and the client is closed, so a UI that reacts to it
  /// can retry immediately without racing the cleanup.
  Future<void> _fail(Object error) =>
      _failWith(classifyTunnelFailure(error), error);

  Future<void> _failWith(SessionFailure failure, Object error) async {
    // A stop that won the race already promised the final idle snapshot; a
    // late failure must not resurrect a session or emit into a closed stream.
    if (_phase == SessionPhase.idle || _phase == SessionPhase.stopping) {
      await _teardown();
      return;
    }
    _failure = failure;
    _detail = describeTunnelFailure(error);
    _phase = SessionPhase.failed;
    _wakeSleeps();
    await _teardown();
    _emit();
  }

  Future<void> _teardown() async {
    final forwarder = _forwarder;
    _forwarder = null;
    if (forwarder != null) {
      try {
        await forwarder.stop();
      } on Object {
        // Nothing left to clean up.
      }
    }
    final client = _client;
    _client = null;
    if (client != null) {
      try {
        await client.close();
      } on Object {
        // The tunnel may already be gone.
      }
    }
  }

  /// A sleep that [stop] or a failure cuts short.
  Future<void> _sleep(Duration duration) {
    if (_phase != SessionPhase.online) return Future<void>.value();
    final completer = Completer<void>();
    _sleeps.add(completer);
    final timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future.whenComplete(() {
      timer.cancel();
      _sleeps.remove(completer);
    });
  }

  void _wakeSleeps() {
    for (final completer in _sleeps.toList()) {
      if (!completer.isCompleted) completer.complete();
    }
  }

  void _emit() {
    _status = SessionStatus(
      phase: _phase,
      localPort: _localPort,
      path: _path,
      failure: _failure,
      detail: _detail,
      activeConnections: _forwarder?.activeConnections ?? 0,
      bytesUp: _forwarder?.bytesUp ?? 0,
      bytesDown: _forwarder?.bytesDown ?? 0,
    );
    if (!_statuses.isClosed) _statuses.add(_status);
  }

  Future<void> _closeStreams() async {
    await _statuses.close();
    await _paths.close();
    await _relayPings.close();
  }
}
