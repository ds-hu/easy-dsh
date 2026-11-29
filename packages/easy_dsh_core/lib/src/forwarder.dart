// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'tunnel.dart';

/// A loopback TCP listener that splices every accepted connection into the
/// tunnel. The DeepSeek Harness door speaks HTTP and WebSocket on the wire,
/// and the door mints its cookie for whatever authority the browser uses, so
/// a transparent byte forwarder is all a browser needs: no HTTP parsing, no
/// header rewriting, no second cookie jar.
final class LocalForwarder {
  /// Creates a forwarder that dials [targetPort] on the tunnel. [preferredPort]
  /// is tried first, then port 0.
  LocalForwarder({
    required this.client,
    required this.targetPort,
    required this.preferredPort,
  });

  /// The tunnel sockets are opened through.
  final TunnelClient client;

  /// The virtual port to dial on the server.
  final int targetPort;

  /// The loopback port to try first.
  final int preferredPort;

  final Set<_Pair> _pairs = {};
  final Set<Completer<void>> _idle = {};

  ServerSocket? _listener;

  // Cancelled by stop(), which the lint cannot see from here.
  // ignore: cancel_subscriptions
  StreamSubscription<Socket>? _accepting;
  int? _port;
  int _connections = 0;
  int _bytesUp = 0;
  int _bytesDown = 0;
  bool _stopped = false;

  /// The bound loopback port, or null before [start] and after [stop].
  int? get port => _port;

  /// Connections currently being spliced.
  int get activeConnections => _pairs.length;

  /// Connections accepted since [start], including closed ones.
  int get totalConnections => _connections;

  /// Bytes sent into the tunnel.
  int get bytesUp => _bytesUp;

  /// Bytes received from the tunnel.
  int get bytesDown => _bytesDown;

  /// Binds the listener and starts accepting. Throws [SocketException] when
  /// neither [preferredPort] nor a free port can be bound.
  Future<int> start() async {
    if (_stopped) throw StateError('this forwarder was stopped');
    if (_listener != null) return _port!;
    SocketException? failure;
    for (final candidate in [preferredPort, 0]) {
      try {
        final listener = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          candidate,
        );
        _listener = listener;
        _port = listener.port;
        _accepting = listener.listen(_accept);
        return listener.port;
      } on SocketException catch (error) {
        failure = error;
      }
    }
    throw failure ?? const SocketException('no loopback port available');
  }

  /// Stops accepting and destroys every spliced connection.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    final accepting = _accepting;
    _accepting = null;
    await accepting?.cancel();
    final listener = _listener;
    _listener = null;
    _port = null;
    if (listener != null) await listener.close();
    for (final pair in _pairs.toList()) {
      pair.destroy();
    }
    _pairs.clear();
    for (final completer in _idle.toList()) {
      if (!completer.isCompleted) completer.complete();
    }
  }

  void _accept(Socket local) {
    _connections++;
    unawaited(_serve(local));
  }

  Future<void> _serve(Socket local) async {
    try {
      local.setOption(SocketOption.tcpNoDelay, true);
    } on Object {
      // A socket that cannot be tuned still forwards.
    }
    final Socket upstream;
    try {
      upstream = await client.connect(port: targetPort);
    } on Object {
      local.destroy();
      return;
    }
    if (_stopped) {
      local.destroy();
      upstream.destroy();
      return;
    }
    final pair = _Pair(local, upstream);
    _pairs.add(pair);
    try {
      // Half-close each way: when one side finishes sending, the other sees a
      // FIN, which is exactly what keep-alive HTTP and WebSocket closes mean.
      final intoTunnel = upstream
          .addStream(
            local.map((chunk) {
              _bytesUp += chunk.length;
              return chunk;
            }),
          )
          .then((_) => upstream.close());
      final outOfTunnel = local
          .addStream(
            upstream.map((chunk) {
              _bytesDown += chunk.length;
              return chunk;
            }),
          )
          .then((_) => local.close());
      await Future.wait([
        intoTunnel.catchError((Object _) {}),
        outOfTunnel.catchError((Object _) {}),
      ]);
    } on Object {
      // A broken pair is torn down below; the browser reconnects.
    } finally {
      pair.destroy();
      _pairs.remove(pair);
      for (final completer in _idle.toList()) {
        if (!completer.isCompleted) completer.complete();
      }
    }
  }
}

/// The two sockets of one spliced connection.
final class _Pair {
  _Pair(this.local, this.upstream);

  final Socket local;
  final Socket upstream;

  void destroy() {
    try {
      local.destroy();
    } on Object {
      // Already gone.
    }
    try {
      upstream.destroy();
    } on Object {
      // Already gone.
    }
  }
}
