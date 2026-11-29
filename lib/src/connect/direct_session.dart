// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// Checks one direct origin and reports whether it answered.
typedef DirectProbeCheck = Future<DirectProbeResult> Function(
  DirectAddress address,
);

/// A session to a Harness reached straight over HTTP(S).
///
/// It has no tunnel and no forwarder: "online" means the origin answered. The
/// latency on the trace is that HTTP round trip, so the instrument keeps
/// meaning the same thing in every mode.
final class DirectSession implements SessionDriver {
  /// Creates a session for [link], using [check] for each probe.
  DirectSession({
    required this.link,
    required this.check,
    this.timeout = const Duration(seconds: 5),
    this.probeInterval = const Duration(seconds: 3),
    this.failureLimit = 2,
  });

  /// The direct link this session dials.
  final DirectLink link;

  /// How one probe is made; tests answer without a network.
  final DirectProbeCheck check;

  /// How long one probe may take.
  final Duration timeout;

  /// Spacing between probes once online.
  final Duration probeInterval;

  /// Consecutive failed probes that end the session.
  final int failureLimit;

  final StreamController<SessionStatus> _statuses =
      StreamController<SessionStatus>.broadcast();
  final StreamController<TunnelPath> _paths =
      StreamController<TunnelPath>.broadcast();
  final Set<Completer<void>> _sleeps = {};

  SessionPhase _phase = SessionPhase.idle;
  SessionStatus _status = const SessionStatus(phase: SessionPhase.idle);
  TunnelPath? _path;
  SessionFailure? _failure;
  String? _detail;
  bool _used = false;

  @override
  SessionStatus get status => _status;

  @override
  Stream<SessionStatus> get statuses => _statuses.stream;

  @override
  Stream<TunnelPath> get paths => _paths.stream;

  @override
  Stream<Duration> get relayPings => const Stream<Duration>.empty();

  @override
  Future<void> start() async {
    if (_used) return;
    _used = true;
    _phase = SessionPhase.connecting;
    _emit();
    final outcome = await _probe();
    if (_phase != SessionPhase.connecting) return;
    if (!outcome.reachable) {
      await _fail(outcome);
      return;
    }
    _accept(outcome);
    _phase = SessionPhase.online;
    _emit();
    if (_path != null) _paths.add(_path!);
    unawaited(_probeLoop());
  }

  @override
  Future<void> stop() async {
    if (_phase == SessionPhase.stopping || _phase == SessionPhase.idle) return;
    _phase = SessionPhase.stopping;
    _emit();
    _wakeSleeps();
    _phase = SessionPhase.idle;
    _emit();
    await _closeStreams();
  }

  Future<void> _probeLoop() async {
    var failures = 0;
    while (_phase == SessionPhase.online) {
      await _sleep(probeInterval);
      if (_phase != SessionPhase.online) return;
      final outcome = await _probe();
      if (_phase != SessionPhase.online) return;
      if (!outcome.reachable) {
        failures++;
        if (failures >= failureLimit) {
          await _fail(outcome);
          return;
        }
        continue;
      }
      failures = 0;
      _accept(outcome);
      _emit();
      if (_path != null) _paths.add(_path!);
    }
  }

  Future<DirectProbeResult> _probe() async {
    try {
      return await check(parseDirectAddress(link.origin.toString()));
    } on Object catch (error) {
      return DirectProbeResult(
        reachable: false,
        isHarness: false,
        latency: Duration.zero,
        failure: DirectProbeFailure.unknown,
        detail: error.toString(),
      );
    }
  }

  void _accept(DirectProbeResult outcome) {
    _path = TunnelPath(latency: outcome.latency, direct: true);
    _failure = null;
    _detail = null;
  }

  Future<void> _fail(DirectProbeResult outcome) async {
    _failure = _failureOf(outcome.failure);
    _detail = outcome.detail ?? outcome.statusCode?.toString();
    _phase = SessionPhase.failed;
    _wakeSleeps();
    _emit();
    await _closeStreams();
  }

  static SessionFailure _failureOf(DirectProbeFailure? failure) =>
      switch (failure) {
        DirectProbeFailure.unreachable => SessionFailure.hostUnreachable,
        DirectProbeFailure.timeout => SessionFailure.hostTimeout,
        DirectProbeFailure.tlsRejected => SessionFailure.tlsRejected,
        DirectProbeFailure.notHttp => SessionFailure.hostUnreachable,
        DirectProbeFailure.unknown || null => SessionFailure.unknown,
      };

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
      origin: link.origin,
      launchUri: link.launchUri,
      path: _path,
      failure: _failure,
      detail: _detail,
    );
    if (!_statuses.isClosed) _statuses.add(_status);
  }

  Future<void> _closeStreams() async {
    if (!_statuses.isClosed) await _statuses.close();
    if (!_paths.isClosed) await _paths.close();
  }
}
