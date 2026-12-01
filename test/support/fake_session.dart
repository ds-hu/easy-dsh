// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// A [SessionDriver] the test drives by hand. Nothing here touches the
/// network or the native tunnel.
final class FakeSession implements SessionDriver {
  FakeSession();

  final StreamController<SessionStatus> _statuses =
      StreamController<SessionStatus>.broadcast(sync: true);
  final StreamController<TunnelPath> _paths =
      StreamController<TunnelPath>.broadcast(sync: true);
  final StreamController<Duration> _relay =
      StreamController<Duration>.broadcast(sync: true);

  SessionStatus _status = const SessionStatus(phase: SessionPhase.idle);
  TunnelPath? _path;
  int? _localPort;

  /// Whether [start] ran.
  bool started = false;

  /// When set, [start] waits for it, the way a real session boots.
  Completer<void>? startGate;

  /// Whether [stop] ran.
  bool stopped = false;

  @override
  Stream<SessionStatus> get statuses => _statuses.stream;

  @override
  SessionStatus get status => _status;

  @override
  Stream<TunnelPath> get paths => _paths.stream;

  @override
  Stream<Duration> get relayPings => _relay.stream;

  @override
  Future<void> start() async {
    started = true;
    _emit(const SessionStatus(phase: SessionPhase.connecting));
    final gate = startGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> stop() async {
    stopped = true;
    _emit(const SessionStatus(phase: SessionPhase.stopping));
    _emit(const SessionStatus(phase: SessionPhase.idle));
    await _statuses.close();
    await _paths.close();
    await _relay.close();
  }

  /// Reports a tunnel that came up.
  void becomeOnline({int localPort = 18080}) {
    _localPort = localPort;
    _emit(
      SessionStatus(
        phase: SessionPhase.online,
        localPort: localPort,
        path: _path,
      ),
    );
  }

  /// Reports one probe, the way a real session does: as a path event and as
  /// an online snapshot that carries it.
  void reportPath({
    bool direct = true,
    Duration latency = const Duration(milliseconds: 12),
  }) {
    final path = TunnelPath(
      latency: latency,
      direct: direct,
      endpoint: direct ? '203.0.113.7:41641' : null,
      relayCode: direct ? null : 'hkg',
      relayRegionId: direct ? 0 : 1,
    );
    _path = path;
    _paths.add(path);
    _emit(
      SessionStatus(
        phase: SessionPhase.online,
        localPort: _localPort,
        path: path,
      ),
    );
  }

  /// Reports a relay round trip.
  void reportRelayPing(Duration latency) => _relay.add(latency);

  /// Reports a failure.
  void fail(SessionFailure failure, {String? detail}) {
    _emit(
      SessionStatus(
        phase: SessionPhase.failed,
        failure: failure,
        detail: detail,
        bytesUp: 2048,
        bytesDown: 4096,
        activeConnections: 1,
      ),
    );
  }

  void _emit(SessionStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }
}

/// Hands out [FakeSession]s and keeps them for the test to drive.
final class FakeTunnel {
  /// Creates a tunnel factory.
  FakeTunnel();

  /// Every session the app asked for, in order.
  final List<FakeSession> sessions = <FakeSession>[];

  /// The plugin links the app dialled.
  final List<PluginLink> links = <PluginLink>[];

  /// The most recent session.
  FakeSession get last => sessions.last;

  /// Gate handed to the next session's [FakeSession.start].
  Completer<void>? nextStartGate;

  /// The session factory to hand to `AppModel`.
  SessionDriver call(PluginLink link) {
    links.add(link);
    final session = FakeSession()..startGate = nextStartGate;
    sessions.add(session);
    return session;
  }
}
