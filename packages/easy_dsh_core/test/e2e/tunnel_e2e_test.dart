// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

/// The whole client path against a real tunnel: the native library dials a
/// server on a local DERP relay, the forwarder binds loopback, and a plain
/// `HttpClient` and `WebSocket` reach a door that behaves like the DeepSeek
/// Harness one. Hermetic: no public relay, no network, no device.
@Tags(['native'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:easy_dsh_core/testing.dart';
import 'package:libtailcat/libtailcat.dart';
import 'package:test/test.dart';

void main() {
  final relayPath = testRelayPath;
  final skip = relayPath == null
      ? 'set EASY_DSH_TEST_RELAY to a locally built testrelay '
            '(dart run tool/testrelay/build.dart)'
      : null;

  test(
    'a browser reaches the Harness door through the tunnel',
    () async {
      final relay = await LocalRelay.start(relayPath!);
      addTearDown(relay.stop);
      final keys = TailcatKeys.generate();
      final server = await TailcatServer.start(
        TailcatServerConfig(region: relay.region),
      );
      addTearDown(() => server.close(drain: false));
      final door = await FakeDoor.start(server);
      addTearDown(door.close);

      final saved = SavedServer(
        id: 'e2e',
        label: 'End to end',
        address: server.address.reveal(),
        privateKey: keys.privateKey.reveal(),
        publicKey: keys.publicKey,
        createdAt: DateTime.utc(2026),
        forwardedPort: 0,
      );
      final session = TunnelSession(
        server: saved,
        clientFactory: LiveTunnelClient.open,
        connectTimeout: const Duration(minutes: 1),
        fastProbeInterval: const Duration(milliseconds: 250),
        slowProbeInterval: const Duration(seconds: 1),
        relayPingInterval: const Duration(seconds: 2),
      );
      addTearDown(session.stop);
      await session.start();

      final status = session.status;
      expect(
        status.isOnline,
        isTrue,
        reason: 'phase ${status.phase.name}: ${status.detail ?? 'no detail'}',
      );
      expect(status.path, isNotNull, reason: 'a path report is expected');
      // A loopback relay can measure a sub-millisecond round trip that the
      // protocol reports as zero; what matters here is that a report arrived.
      expect(status.path!.latency, greaterThanOrEqualTo(Duration.zero));
      expect(status.localPort, isNotNull);
      final base = status.localUri!;

      final http = HttpClient();
      addTearDown(http.close);

      // 1. The door trades the first visit for its session cookie.
      final bootstrap = await http.getUrl(base.replace(path: '/'));
      bootstrap.followRedirects = false;
      final bootstrapResponse = await bootstrap.close();
      expect(bootstrapResponse.statusCode, HttpStatus.seeOther);
      final minted = bootstrapResponse.cookies
          .where((cookie) => cookie.name == FakeDoor.cookieName)
          .toList();
      expect(minted, hasLength(1), reason: 'the door must set its cookie');
      await bootstrapResponse.drain<void>();
      final cookie = '${FakeDoor.cookieName}=${minted.single.value}';

      // 2. With the cookie, the page loads through the same splice.
      final page = await _get(http, base.replace(path: '/'), cookie);
      expect(page.status, HttpStatus.ok);
      expect(page.body, contains(FakeDoor.pageTitle));

      // 3. API calls carry the cookie as well.
      final facts = await _get(http, base.replace(path: '/api/facts'), cookie);
      expect(facts.status, HttpStatus.ok);
      expect(facts.body, contains('"ok":true'));

      // 4. WebSocket upgrades pass through untouched.
      final socket = await WebSocket.connect(
        base.replace(scheme: 'ws', path: '/ws').toString(),
        headers: {HttpHeaders.cookieHeader: cookie},
      );
      socket.add('hello through the splice');
      final echoed = await socket.first;
      expect(echoed, 'hello through the splice');
      await socket.close();

      expect(door.requests, greaterThanOrEqualTo(4));
      // Status is a snapshot taken on each probe; the probes keep running, so
      // wait for one that has seen the traffic above.
      await _until(
        () => session.status.bytesUp > 0 && session.status.bytesDown > 0,
        timeout: const Duration(seconds: 15),
      );
    },
    skip: skip,
    tags: ['native'],
  );
}

Future<void> _until(bool Function() ready, {required Duration timeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<({int status, String body})> _get(
  HttpClient client,
  Uri url,
  String cookie,
) async {
  final request = await client.getUrl(url);
  request.headers.set(HttpHeaders.cookieHeader, cookie);
  final response = await request.close();
  return (
    status: response.statusCode,
    body: await response.transform(utf8.decoder).join(),
  );
}
