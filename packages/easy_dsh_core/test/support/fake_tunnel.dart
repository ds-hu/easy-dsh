// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// A [TunnelClient] whose "tunnel" is a plain loopback TCP server, so the
/// forwarder and the session can be tested without the native library.
final class FakeTunnelClient implements TunnelClient {
  FakeTunnelClient({
    required this.targetPort,
    this.publicKey = 'nodekey:fake',
    this.probeResponses = const <Object>[],
    this.relayDelay = const Duration(milliseconds: 9),
  });

  /// The loopback port `connect` dials.
  final int targetPort;

  @override
  final String publicKey;

  /// Results returned by [probe]: a [TunnelPath], or an object to throw. The
  /// last entry repeats once the list runs out; an empty list means a relayed
  /// path with 12 ms.
  final List<Object> probeResponses;

  /// What [relayPing] returns.
  final Duration relayDelay;

  /// Ports passed to [connect], in order.
  final List<int> connectCalls = [];

  /// When set, the next probe waits for it before answering.
  Completer<TunnelPath>? probeGate;

  /// Whether a probe reached [probeGate].
  bool probeStarted = false;

  /// Whether [close] ran.
  bool closed = false;

  int _probeIndex = 0;

  @override
  Future<Socket> connect({required int port, Duration? timeout}) {
    if (closed) throw const SocketException('the fake tunnel is closed');
    connectCalls.add(port);
    return Socket.connect(InternetAddress.loopbackIPv4, targetPort);
  }

  @override
  Future<TunnelPath> probe({Duration? timeout}) async {
    final gate = probeGate;
    if (gate != null) {
      probeStarted = true;
      await gate.future;
    }
    if (probeResponses.isEmpty) {
      return const TunnelPath(
        latency: Duration(milliseconds: 12),
        direct: false,
        relayCode: 'hkg',
        relayRegionId: 2,
      );
    }
    final index = _probeIndex < probeResponses.length
        ? _probeIndex++
        : probeResponses.length - 1;
    final response = probeResponses[index];
    if (response is TunnelPath) return response;
    throw response;
  }

  @override
  Future<Duration> relayPing({Duration? timeout}) async => relayDelay;

  @override
  Future<void> close() async {
    closed = true;
  }
}

/// A loopback echo server the fake tunnel dials.
final class EchoServer {
  EchoServer._(this._server, this._subscriptions);

  final ServerSocket _server;
  final List<StreamSubscription<Socket>> _subscriptions;

  static Future<EchoServer> start() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final subscriptions = <StreamSubscription<Socket>>[];
    subscriptions.add(
      server.listen((socket) {
        socket.listen(socket.add, onDone: socket.destroy);
      }),
    );
    return EchoServer._(server, subscriptions);
  }

  int get port => _server.port;

  Future<void> stop() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _server.close();
  }
}
