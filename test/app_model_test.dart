// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void main() {
  group('AppModel', () {
    test('loads the stored book and the remembered selection', () async {
      final harness = await Harness.create(
        servers: [
          testServer(id: 'a', label: 'Home'),
          testServer(
            id: 'b',
            label: 'Study',
            lastOpenedAt: DateTime.utc(2026, 2, 1),
          ),
        ],
      );
      expect(harness.model.loading, isFalse);
      expect(harness.model.book.servers.map((server) => server.id), ['a', 'b']);
      expect(harness.model.selectedServer?.id, 'a');
      expect(harness.model.book.byRecent().first.id, 'b');
    });

    test('offers a reset when the stored book is damaged', () async {
      final harness = await Harness.create(damaged: true);
      expect(harness.model.loadError, isNotNull);
      expect(harness.model.book.isEmpty, isTrue);

      await harness.model.resetBook();
      expect(harness.model.loadError, isNull);
      expect(harness.store.contents, isNotNull);
      expect(harness.model.book.isEmpty, isTrue);
    });

    test('adds a server with a generated identity and selects it', () async {
      final harness = await Harness.create();
      final server = await harness.model.addServer(
        address: testServer().address,
        label: 'Desk',
      );
      expect(server.label, 'Desk');
      expect(server.publicKey, 'nodekey:new');
      expect(harness.model.selectedServer?.id, server.id);
      expect(harness.store.contents, contains('Desk'));
    });

    test('connects, follows probes and reports the live figure', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);

      await harness.model.connect(server);
      expect(harness.tunnel.servers.single, server);
      expect(harness.model.phase, SessionPhase.connecting);
      expect(harness.model.isOnline, isFalse);

      final session = harness.tunnel.last;
      session.becomeOnline(localPort: 19001);
      expect(harness.model.isOnline, isTrue);
      expect(harness.model.localUri.toString(), 'http://127.0.0.1:19001');

      session
        ..reportPath(latency: const Duration(milliseconds: 18))
        ..reportPath(direct: false, latency: const Duration(milliseconds: 74))
        ..reportRelayPing(const Duration(milliseconds: 66));

      expect(harness.model.path?.direct, isFalse);
      expect(harness.model.path?.relayLabel, 'HKG');
      expect(harness.model.latencyHistory, hasLength(2));
      expect(harness.model.relayPing, const Duration(milliseconds: 66));

      await Future<void>.delayed(Duration.zero);
      expect(
        harness.model.book.byId(server.id)?.lastOpenedAt,
        isNotNull,
        reason: 'coming online marks the server as recently opened',
      );
    });

    test('surfaces a classified failure', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);
      await harness.model.connect(server);
      harness.tunnel.last.fail(
        SessionFailure.relayUnreachable,
        detail: 'timeout talking to the relay',
      );
      expect(harness.model.phase, SessionPhase.failed);
      expect(harness.model.status.failure, SessionFailure.relayUnreachable);
      expect(harness.model.status.detail, 'timeout talking to the relay');
    });

    test('disconnects and reaches idle', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);
      await harness.model.connect(server);
      harness.tunnel.last
        ..becomeOnline()
        ..reportPath();
      expect(harness.model.isOnline, isTrue);

      await harness.model.disconnect();
      expect(harness.tunnel.last.stopped, isTrue);
      expect(harness.model.phase, SessionPhase.idle);
      expect(harness.model.path, isNull);
      expect(harness.model.latencyHistory, isEmpty);
    });

    test('retry starts a fresh session for the same server', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);
      await harness.model.connect(server);
      harness.tunnel.last.fail(SessionFailure.networkFailed);

      await harness.model.retry();
      expect(harness.tunnel.sessions, hasLength(2));
      expect(harness.tunnel.last, isNot(harness.tunnel.sessions.first));
      expect(harness.tunnel.last.started, isTrue);
    });

    test('deleting the live server stops its tunnel first', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);
      await harness.model.connect(server);
      harness.tunnel.last.becomeOnline();

      await harness.model.removeServer(server);
      expect(harness.tunnel.last.stopped, isTrue);
      expect(harness.model.book.isEmpty, isTrue);
      expect(harness.model.sessionServer, isNull);
    });

    test('renames and re-ports persist', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);

      await harness.model.renameServer(server, '  Study Mac  ');
      expect(harness.model.book.byId(server.id)?.label, 'Study Mac');

      await harness.model.updatePorts(
        harness.model.book.byId(server.id)!,
        tunnelPort: 13080,
        forwardedPort: 0,
      );
      expect(harness.model.book.byId(server.id)?.forwardedPort, 0);
      expect(harness.store.contents, contains('Study Mac'));
    });

    test('opens the live address only while online', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);

      expect(await harness.model.openExternally(), isFalse);
      expect(harness.opened, isEmpty);

      await harness.model.connect(server);
      harness.tunnel.last.becomeOnline(localPort: 18080);
      expect(await harness.model.openExternally(), isTrue);
      expect(harness.opened.single.toString(), 'http://127.0.0.1:18080');
    });

    test('reads address metadata once and caches it', () async {
      final server = testServer();
      final harness = await Harness.create(servers: [server]);
      final info = harness.model.addressInfoFor(server);
      expect(info?.publicKey, startsWith('nodekey:'));
      expect(harness.model.addressInfoFor(server), same(info));
    });

    test('propagates a rejected address from the inspector', () async {
      final harness = await Harness.create(answerInspect: false);
      expect(
        () => harness.model.inspect(testServer().address),
        throwsA(isA<TunnelOpenException>()),
      );
    });
  });
}
