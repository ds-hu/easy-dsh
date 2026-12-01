// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/storage/file_book_store.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/appearance_store.dart';
import 'support/harness.dart';
import 'support/local_runtime.dart';

const String _v1Book =
    '{"version":1,"servers":[{"id":"old-1","label":"Old Mac",'
    '"address":"tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f",'
    '"private_key":"priv-old","public_key":"nodekey:old",'
    '"tunnel_port":13080,"forwarded_port":18080,'
    '"created_at":"2026-01-02T03:04:05.000Z"}],"selected_id":"old-1"}';

void main() {
  group('AppModel', () {
    test('loads the stored book and the remembered selection', () async {
      final harness = await Harness.create(
        assistants: [
          testAssistant(id: 'a', label: 'Home'),
          testAssistant(
            id: 'b',
            label: 'Study',
            lastOpenedAt: DateTime.utc(2026, 2),
          ),
        ],
      );
      expect(harness.model.loading, isFalse);
      expect(harness.model.book.assistants.map((assistant) => assistant.id), [
        'a',
        'b',
      ]);
      expect(harness.model.selectedAssistant?.id, 'a');
      expect(harness.model.book.byRecent().first.id, 'b');
    });

    test('migrates a version 1 servers document on read', () async {
      final harness = await Harness.create(stored: _v1Book);
      final migrated = harness.model.book.assistants.single;
      expect(migrated.id, 'old-1');
      expect(migrated.label, 'Old Mac');
      expect(migrated.kind, AssistantKind.plugin);
      expect(migrated.plugin?.address, contains('tc4f0a1b2c3d4e5f'));
      expect(migrated.plugin?.privateKey, 'priv-old');
      expect(migrated.plugin?.tunnelPort, defaultTunnelPort);
      expect(migrated.plugin?.forwardedPort, defaultForwardedPort);
      expect(harness.model.selectedAssistant?.id, 'old-1');
    });

    test('offers a reset when the stored book cannot be read', () async {
      final harness = await Harness.create(
        bookReadError: const FileSystemException('permission denied'),
      );
      expect(harness.model.loading, isFalse);
      expect(harness.model.loadError, isNotNull);
      expect(harness.model.book.isEmpty, isTrue);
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

    test(
      'adds a plugin assistant with a generated identity and selects it',
      () async {
        final harness = await Harness.create();
        final assistant = await harness.model.addPluginAssistant(
          address: testAssistant().plugin!.address,
          label: 'Desk',
        );
        expect(assistant.label, 'Desk');
        expect(assistant.kind, AssistantKind.plugin);
        expect(assistant.plugin?.publicKey, 'nodekey:new');
        expect(harness.model.selectedAssistant?.id, assistant.id);
        expect(harness.store.contents, contains('Desk'));
      },
    );

    test('adds a direct assistant with its origin and token', () async {
      final harness = await Harness.create();
      final assistant = await harness.model.addDirectAssistant(
        origin: Uri.parse('http://192.168.1.20:3080/'),
        label: 'Desk mini',
        token: 'tok-abcdef123456',
      );
      expect(assistant.kind, AssistantKind.direct);
      expect(assistant.direct?.origin.toString(), 'http://192.168.1.20:3080');
      expect(assistant.direct?.token, 'tok-abcdef123456');
      expect(harness.model.selectedAssistant?.id, assistant.id);
      expect(harness.store.contents, contains('Desk mini'));
    });

    test('keeps one local assistant per device', () async {
      final local = testAssistant(
        id: 'local-1',
        label: 'This device',
        kind: AssistantKind.local,
      );
      final harness = await Harness.create(assistants: [local]);
      expect(harness.model.book.hasLocal, isTrue);

      final existing = await harness.model.addLocalAssistant(label: 'Again');
      expect(existing.id, local.id);
      expect(harness.model.book.assistants, hasLength(1));
    });

    test('refuses a local deployment when the build has no runtime', () async {
      final harness = await Harness.create();
      await expectLater(
        harness.model.addLocalAssistant(label: 'This device'),
        throwsA(isA<UnsupportedError>()),
      );
      expect(harness.model.book.hasLocal, isFalse);
    });

    test('connects, follows probes and reports the live figure', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);

      await harness.model.connect(assistant);
      expect(harness.tunnel.links.single, assistant.plugin);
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
        harness.model.book.byId(assistant.id)?.lastOpenedAt,
        isNotNull,
        reason: 'coming online marks the assistant as recently opened',
      );
    });

    test('a direct session comes online from the probe', () async {
      final assistant = testAssistant(
        kind: AssistantKind.direct,
        origin: Uri.parse('http://192.168.1.20:3080'),
      );
      final harness = await Harness.create(assistants: [assistant]);

      await harness.model.connect(assistant);
      // The session's streams deliver their snapshots in a microtask.
      await Future<void>.delayed(Duration.zero);
      expect(harness.model.isOnline, isTrue);
      expect(harness.model.localUri.toString(), 'http://192.168.1.20:3080');
      expect(harness.model.path?.direct, isTrue);
      expect(harness.model.path?.latency, const Duration(milliseconds: 12));
      expect(
        harness.probes.single.origin.toString(),
        'http://192.168.1.20:3080',
      );
      expect(harness.tunnel.sessions, isEmpty);

      // The direct session keeps a probe loop alive; end it with the test.
      await harness.model.disconnect();
    });

    test('a direct failure is classified for the UI', () async {
      final assistant = testAssistant(kind: AssistantKind.direct);
      final harness = await Harness.create(
        assistants: [assistant],
        directProbe: (address) async => const DirectProbeResult(
          reachable: false,
          isHarness: false,
          latency: Duration(milliseconds: 500),
          failure: DirectProbeFailure.tlsRejected,
          detail: 'certificate verify failed',
        ),
      );
      await harness.model.connect(assistant);
      await Future<void>.delayed(Duration.zero);
      expect(harness.model.phase, SessionPhase.failed);
      expect(harness.model.status.failure, SessionFailure.tlsRejected);
      expect(harness.model.status.detail, 'certificate verify failed');
    });

    test('surfaces a classified failure', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      await harness.model.connect(assistant);
      harness.tunnel.last.fail(
        SessionFailure.relayUnreachable,
        detail: 'timeout talking to the relay',
      );
      expect(harness.model.phase, SessionPhase.failed);
      expect(harness.model.status.failure, SessionFailure.relayUnreachable);
      expect(harness.model.status.detail, 'timeout talking to the relay');
    });

    test('disconnects and reaches idle', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      await harness.model.connect(assistant);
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

    test('cancels a connect that is still booting', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      harness.tunnel.nextStartGate = Completer<void>();
      final connecting = harness.model.connect(assistant);
      await Future<void>.delayed(Duration.zero);
      expect(harness.model.phase, SessionPhase.connecting);

      final cancelling = harness.model.disconnect();
      harness.tunnel.last.startGate!.complete();
      await cancelling;
      await connecting;

      expect(harness.model.phase, SessionPhase.idle);
      expect(harness.model.sessionAssistant, isNull);
      expect(harness.tunnel.last.stopped, isTrue);
    });

    test('deleting an assistant cancels its booting connect', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      harness.tunnel.nextStartGate = Completer<void>();
      final connecting = harness.model.connect(assistant);
      await Future<void>.delayed(Duration.zero);

      final removing = harness.model.removeAssistant(assistant);
      harness.tunnel.last.startGate!.complete();
      await removing;
      await connecting;

      expect(harness.model.book.isEmpty, isTrue);
      expect(harness.model.phase, SessionPhase.idle);
      expect(harness.tunnel.last.stopped, isTrue);
    });

    test('disconnects a local server that is still booting', () async {
      final runtime = FakeLocalRuntime()
        ..probeResult = const LocalProbe(supported: true, rootfsReady: true)
        ..failStartOnStop = true;
      final local = testAssistant(kind: AssistantKind.local);
      final harness = await Harness.create(
        assistants: [local],
        localRuntime: runtime,
      );

      final connecting = harness.model.connect(local);
      for (var attempt = 0; attempt < 10; attempt++) {
        if (runtime.startCalls > 0) break;
        await Future<void>.delayed(Duration.zero);
      }
      expect(runtime.startCalls, 1);

      // Cancel signals the boot instead of waiting out its 90-second timeout.
      await harness.model.disconnect();

      expect(harness.model.status.phase, SessionPhase.idle);
      expect(runtime.stopCalls, greaterThanOrEqualTo(1));
      await connecting;
    });

    test('retry starts a fresh session for the same assistant', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      await harness.model.connect(assistant);
      harness.tunnel.last.fail(SessionFailure.networkFailed);

      await harness.model.retry();
      expect(harness.tunnel.sessions, hasLength(2));
      expect(harness.tunnel.last, isNot(harness.tunnel.sessions.first));
      expect(harness.tunnel.last.started, isTrue);
    });

    test('deleting the live assistant stops its session first', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      await harness.model.connect(assistant);
      harness.tunnel.last.becomeOnline();

      await harness.model.removeAssistant(assistant);
      expect(harness.tunnel.last.stopped, isTrue);
      expect(harness.model.book.isEmpty, isTrue);
      expect(harness.model.sessionAssistant, isNull);
    });

    test('renames and re-ports persist', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);

      await harness.model.renameAssistant(assistant, '  Study Mac  ');
      expect(harness.model.book.byId(assistant.id)?.label, 'Study Mac');

      await harness.model.updatePorts(
        harness.model.book.byId(assistant.id)!,
        tunnelPort: 13080,
        forwardedPort: 0,
      );
      expect(harness.model.book.byId(assistant.id)?.plugin?.forwardedPort, 0);
      expect(harness.store.contents, contains('Study Mac'));
    });

    test('opens the live address only while online', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);

      expect(await harness.model.openExternally(), isFalse);
      expect(harness.opened, isEmpty);
      expect(harness.model.harnessUri, isNull);

      await harness.model.connect(assistant);
      harness.tunnel.last.becomeOnline();
      expect(await harness.model.openExternally(), isTrue);
      expect(harness.opened.single.toString(), 'http://127.0.0.1:18080');
      expect(
        harness.model.harnessUri.toString(),
        'http://127.0.0.1:18080',
        reason: 'a tunnel Harness has no launch token',
      );
    });

    test(
      'opens the launch URL of a direct Harness that needs a token',
      () async {
        final assistant = testAssistant(
          kind: AssistantKind.direct,
          origin: Uri.parse('http://192.168.1.20:3080'),
          token: 'launch-capability',
        );
        final harness = await Harness.create(assistants: [assistant]);

        await harness.model.connect(assistant);
        await Future<void>.delayed(Duration.zero);
        expect(harness.model.isOnline, isTrue);
        expect(
          harness.model.localUri.toString(),
          'http://192.168.1.20:3080',
          reason: 'the tokenless origin is still what the UI displays',
        );
        expect(
          harness.model.harnessUri?.queryParameters['token'],
          'launch-capability',
          reason: 'opening the tokenless origin would meet a 401',
        );

        expect(await harness.model.openExternally(), isTrue);
        expect(
          harness.opened.single.queryParameters['token'],
          'launch-capability',
        );

        await harness.model.disconnect();
      },
    );

    test('a local session without a runtime is unsupported', () async {
      final local = testAssistant(kind: AssistantKind.local);
      final harness = await Harness.create(assistants: [local]);
      await harness.model.connect(local);
      expect(harness.model.phase, SessionPhase.failed);
      expect(harness.model.status.failure, SessionFailure.localUnsupported);
    });

    test('reads address metadata once and caches it', () async {
      final assistant = testAssistant();
      final harness = await Harness.create(assistants: [assistant]);
      final info = harness.model.addressInfoFor(assistant);
      expect(info?.publicKey, startsWith('nodekey:'));
      expect(harness.model.addressInfoFor(assistant), same(info));
    });

    test('propagates a rejected address from the inspector', () async {
      final harness = await Harness.create(answerInspect: false);
      expect(
        () => harness.model.inspect(testAssistant().plugin!.address),
        throwsA(isA<TunnelOpenException>()),
      );
    });

    test('the auto-open switch is exclusive across assistants', () async {
      final a = testAssistant(id: 'a', label: 'Home');
      final b = testAssistant(id: 'b', label: 'Study');
      final harness = await Harness.create(assistants: [a, b]);

      await harness.model.setAutoOpen(a, open: true);
      expect(harness.model.book.byId('a')?.autoOpen, isTrue);
      expect(harness.model.book.byId('b')?.autoOpen, isFalse);

      await harness.model.setAutoOpen(b, open: true);
      expect(harness.model.book.byId('a')?.autoOpen, isFalse);
      expect(harness.model.book.byId('b')?.autoOpen, isTrue);

      await harness.model.setAutoOpen(b, open: false);
      expect(harness.model.book.byId('a')?.autoOpen, isFalse);
      expect(harness.model.book.byId('b')?.autoOpen, isFalse);
    });

    test('the auto-open request is consumed once', () async {
      final target = testAssistant(autoOpen: true);
      final harness = await Harness.create(assistants: [target]);
      expect(harness.model.autoOpenRequest?.id, target.id);
      expect(harness.model.takeAutoOpenRequest()?.id, target.id);
      expect(harness.model.takeAutoOpenRequest(), isNull);
    });

    test('saves the local environment config', () async {
      final harness = await Harness.create();
      expect(harness.model.hasLocal, isFalse);
      await harness.model.saveLocalConfig(LocalEnvironmentConfig.defaults());
      expect(harness.model.hasLocal, isTrue);
      expect(harness.model.book.local?.runtime, LocalRuntimeKind.host);
    });
  });

  group('appearance', () {
    test('follows the system until a choice is stored', () async {
      final harness = await Harness.create();
      expect(harness.model.themeMode, ThemeMode.system);
      expect(harness.appearance.writes, 0);
    });

    test('loads a stored choice and persists changes', () async {
      final store = MemoryAppearanceStore();
      final harness = await Harness.create(appearanceStore: store);
      expect(harness.model.themeMode, ThemeMode.system);

      await harness.model.setThemeMode(ThemeMode.dark);
      expect(harness.model.themeMode, ThemeMode.dark);
      expect(store.mode, ThemeMode.dark);
      expect(store.writes, 1);

      // Choosing the current mode again is not a write.
      await harness.model.setThemeMode(ThemeMode.dark);
      expect(store.writes, 1);

      final reopened = await Harness.create(appearanceStore: store);
      expect(reopened.model.themeMode, ThemeMode.dark);
    });
  });

  group('FileBookStore', () {
    test('falls back to the version 1 servers file', () async {
      final directory = await Directory.systemTemp.createTemp('easy_dsh_book');
      addTearDown(() => directory.delete(recursive: true));
      final current = File(p.join(directory.path, 'assistants.json'));
      final legacy = File(p.join(directory.path, 'servers.json'));
      await legacy.writeAsString(_v1Book);

      final store = FileBookStore(current, legacyFile: legacy);
      expect(await store.read(), _v1Book);

      await store.write('{"version":2,"assistants":[]}');
      expect(await store.read(), '{"version":2,"assistants":[]}');
      expect(
        await legacy.readAsString(),
        _v1Book,
        reason: 'the migrated-away file is left untouched',
      );
    });
  });
}
