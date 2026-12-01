// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:libtailcat/libtailcat.dart';
import 'package:test/test.dart';

import 'support/fake_tunnel.dart';

const String _address = 'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3';
const String _privateKey =
    'privkey:0000000000000000000000000000000000000000000000000000000000000000';

PluginLink _link({int forwardedPort = 0}) => PluginLink(
  address: _address,
  privateKey: _privateKey,
  publicKey: 'nodekey:fake',
  forwardedPort: forwardedPort,
);

TunnelSession _session(
  TunnelClient client, {
  Duration connectTimeout = const Duration(seconds: 2),
  int probeFailureLimit = 2,
}) => TunnelSession(
  link: _link(),
  clientFactory: (_) => client,
  connectTimeout: connectTimeout,
  probeTimeout: const Duration(milliseconds: 200),
  fastProbeInterval: const Duration(milliseconds: 5),
  slowProbeInterval: const Duration(milliseconds: 5),
  relayPingInterval: const Duration(milliseconds: 5),
  probeFailureLimit: probeFailureLimit,
);

void main() {
  late EchoServer echo;

  setUp(() async {
    echo = await EchoServer.start();
  });

  tearDown(() async {
    await echo.stop();
  });

  test('comes online with a bound port and a path report', () async {
    final client = FakeTunnelClient(targetPort: echo.port);
    final session = _session(client);
    final statuses = <SessionPhase>[];
    final subscription = session.statuses.listen(
      (status) => statuses.add(status.phase),
    );
    addTearDown(subscription.cancel);

    await session.start();
    await _until(() => session.status.isOnline);
    final status = session.status;
    expect(status.localPort, greaterThan(0));
    expect(status.localUri.toString(), startsWith('http://127.0.0.1:'));
    expect(status.failure, isNull);
    expect(status.path?.latency, const Duration(milliseconds: 12));
    expect(status.path?.direct, isFalse);
    expect(status.path?.relayLabel, 'HKG');
    expect(statuses, contains(SessionPhase.connecting));
    expect(statuses, contains(SessionPhase.online));

    // The forwarder really listens: a plain HTTP-less byte round trip works.
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      status.localPort!,
    );
    socket.write('ping');
    expect(String.fromCharCodes(await socket.first), 'ping');
    await socket.close();

    await session.stop();
    expect(session.status.phase, SessionPhase.idle);
    expect(client.closed, isTrue);
  });

  test('a stop during the first probe leaves the session idle', () async {
    final client = FakeTunnelClient(targetPort: echo.port);
    final gate = Completer<TunnelPath>();
    client.probeGate = gate;
    final session = _session(client);
    addTearDown(() => session.stop());

    final starting = session.start();
    await _until(() => client.probeStarted);
    await session.stop();
    expect(session.status.phase, SessionPhase.idle);

    gate.complete(
      const TunnelPath(latency: Duration(milliseconds: 12), direct: false),
    );
    await starting;

    expect(session.status.phase, SessionPhase.idle);
    expect(session.status.path, isNull);
  });

  test('reports relay pings while relayed', () async {
    final client = FakeTunnelClient(targetPort: echo.port);
    final session = _session(client);
    final pings = <Duration>[];
    final subscription = session.relayPings.listen(pings.add);
    addTearDown(subscription.cancel);

    await session.start();
    await _until(() => pings.isNotEmpty);
    expect(pings.first, const Duration(milliseconds: 9));
    await session.stop();
  });

  test('moves to a direct path and reports it', () async {
    final client = FakeTunnelClient(
      targetPort: echo.port,
      probeResponses: const [
        TunnelPath(latency: Duration(milliseconds: 20), direct: false),
        TunnelPath(
          latency: Duration(milliseconds: 3),
          direct: true,
          endpoint: '192.0.2.10:41641',
        ),
      ],
    );
    final session = _session(client);
    final paths = <TunnelPath>[];
    final subscription = session.paths.listen(paths.add);
    addTearDown(subscription.cancel);

    await session.start();
    await _until(() => paths.length >= 2);
    expect(paths.last.direct, isTrue);
    expect(paths.last.endpoint, '192.0.2.10:41641');
    expect(session.status.path?.direct, isTrue);
    await session.stop();
  });

  test('ends the session after repeated probe failures', () async {
    final client = FakeTunnelClient(
      targetPort: echo.port,
      probeResponses: const [
        TunnelPath(latency: Duration(milliseconds: 12), direct: false),
        TailcatFailureException('the relay dropped the connection'),
      ],
    );
    final session = _session(client);
    await session.start();
    await _until(() => session.status.failure == SessionFailure.networkFailed);
    expect(session.status.phase, SessionPhase.failed);
    expect(session.status.detail, contains('relay dropped'));
    expect(client.closed, isTrue);
    await session.stop();
  });

  test('a timeout while connecting is a relay failure, not a hang', () async {
    final client = FakeTunnelClient(
      targetPort: echo.port,
      probeResponses: const [TailcatTimeoutException('relay lookup timed out')],
    );
    final session = _session(client);
    await session.start();
    await _until(() => session.status.phase == SessionPhase.failed);
    expect(session.status.failure, SessionFailure.relayUnreachable);
    expect(client.closed, isTrue);
    await session.stop();
  });

  test('a rejected client config fails before any network I/O', () async {
    final session = TunnelSession(
      link: _link(),
      clientFactory: (_) => throw const TunnelOpenException(
        SessionFailure.addressRejected,
        'that is not a tailcat address',
      ),
    );
    final statuses = <SessionStatus>[];
    final subscription = session.statuses.listen(statuses.add);
    addTearDown(subscription.cancel);
    await session.start();
    expect(session.status.phase, SessionPhase.failed);
    expect(session.status.failure, SessionFailure.addressRejected);
    expect(session.status.detail, contains('tailcat address'));
    await _until(
      () => statuses.isNotEmpty && statuses.last.phase == SessionPhase.failed,
    );
    await session.stop();
  });

  test('stop is idempotent and ends the streams', () async {
    final client = FakeTunnelClient(targetPort: echo.port);
    final session = _session(client);
    await session.start();
    await _until(() => session.status.isOnline);
    await session.stop();
    await session.stop();
    expect(session.status.phase, SessionPhase.idle);
    await expectLater(session.statuses, emitsDone);
  });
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
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
