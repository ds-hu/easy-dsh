// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

import 'support/fake_tunnel.dart';

void main() {
  late EchoServer echo;
  late FakeTunnelClient client;

  setUp(() async {
    echo = await EchoServer.start();
    client = FakeTunnelClient(targetPort: echo.port);
  });

  tearDown(() async {
    await echo.stop();
  });

  test('binds a loopback port and splices bytes both ways', () async {
    final forwarder = LocalForwarder(
      client: client,
      targetPort: defaultTunnelPort,
      preferredPort: 0,
    );
    final port = await forwarder.start();
    expect(port, greaterThan(0));
    expect(forwarder.port, port);

    final local = await Socket.connect(InternetAddress.loopbackIPv4, port);
    local.write('hello tunnel');
    final reply = await local.first;
    expect(String.fromCharCodes(reply), 'hello tunnel');

    // A connected pair stays open until one side closes it.
    await local.close();
    await _until(() => forwarder.activeConnections == 0);
    expect(client.connectCalls, [defaultTunnelPort]);
    expect(forwarder.bytesUp, greaterThanOrEqualTo(12));
    expect(forwarder.bytesDown, greaterThanOrEqualTo(12));
    expect(forwarder.totalConnections, 1);

    await forwarder.stop();
    expect(forwarder.port, isNull);
  });

  test('falls back to a free port when the preferred one is taken', () async {
    final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(blocker.close);
    final forwarder = LocalForwarder(
      client: client,
      targetPort: defaultTunnelPort,
      preferredPort: blocker.port,
    );
    final port = await forwarder.start();
    expect(port, isNot(blocker.port));
    await forwarder.stop();
  });

  test('a broken tunnel does not take the listener down', () async {
    final closedClient = _ClosedClient();
    final forwarder = LocalForwarder(
      client: closedClient,
      targetPort: defaultTunnelPort,
      preferredPort: 0,
    );
    final port = await forwarder.start();
    final local = await Socket.connect(InternetAddress.loopbackIPv4, port);
    // The forwarder destroys the local side when the tunnel cannot dial.
    await local.drain<void>().catchError((Object _) {});
    await _until(() => forwarder.activeConnections == 0);
    expect(forwarder.totalConnections, 1);

    // A second connection is still accepted.
    final again = await Socket.connect(InternetAddress.loopbackIPv4, port);
    await again.drain<void>().catchError((Object _) {});
    expect(forwarder.totalConnections, 2);
    await forwarder.stop();
  });

  test('stop destroys spliced connections', () async {
    final forwarder = LocalForwarder(
      client: client,
      targetPort: defaultTunnelPort,
      preferredPort: 0,
    );
    final port = await forwarder.start();
    final local = await Socket.connect(InternetAddress.loopbackIPv4, port);
    local.write('stay open');
    await local.first;
    await _until(() => forwarder.activeConnections == 1);
    await forwarder.stop();
    expect(forwarder.activeConnections, 0);
    // Writing after the teardown fails or is discarded; either way the
    // forwarder must not keep the pair.
    expect(forwarder.port, isNull);
  });
}

/// A client whose connects fail, standing in for a dead tunnel.
final class _ClosedClient implements TunnelClient {
  @override
  String get publicKey => 'nodekey:closed';

  @override
  Future<Socket> connect({required int port, Duration? timeout}) async =>
      throw const SocketException('tunnel down');

  @override
  Future<TunnelPath> probe({Duration? timeout}) async =>
      const TunnelPath(latency: Duration.zero, direct: false);

  @override
  Future<Duration> relayPing({Duration? timeout}) async => Duration.zero;

  @override
  Future<void> close() async {}
}

Future<void> _until(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
