// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

/// A store that keeps the document in memory, so the library tests need no
/// file system.
final class MemoryStore implements BookStore {
  MemoryStore([this.contents]);

  String? contents;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String value) async => contents = value;
}

/// A store whose first write waits, so two mutations can overlap unless the
/// library serializes them.
final class _GatedStore implements BookStore {
  String? contents;
  final Completer<void> gate = Completer<void>();
  int writes = 0;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String value) async {
    writes++;
    if (writes == 1) await gate.future;
    contents = value;
  }
}

const String _address = 'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3';

LocalEnvironmentConfig _config({String distroId = 'host'}) =>
    LocalEnvironmentConfig(
      runtime: LocalRuntimeKind.host,
      distroId: distroId,
      port: 3080,
    );

void main() {
  late MemoryStore store;
  late AssistantLibrary library;
  var idCounter = 0;

  setUp(() {
    store = MemoryStore();
    idCounter = 0;
    library = AssistantLibrary(
      store: store,
      generator: () =>
          (privateKey: 'privkey:${'0' * 64}', publicKey: 'nodekey:${'1' * 64}'),
      idGenerator: () => 'id-${++idCounter}',
      clock: () => DateTime.utc(2026, 5, 6, 7, 8, 9),
    );
  });

  test('starts empty when nothing was stored', () async {
    expect(await library.load(), isA<AssistantBook>());
    expect(library.book.isEmpty, isTrue);
  });

  test(
    'adds a plugin assistant with a generated identity and persists it',
    () async {
      await library.load();
      final assistant = await library.addPluginAssistant(
        address: _address,
        label: 'Desk',
      );
      expect(assistant.id, 'id-1');
      expect(assistant.kind, AssistantKind.plugin);
      expect(assistant.plugin!.address, _address);
      expect(assistant.plugin!.publicKey, startsWith('nodekey:'));
      expect(assistant.plugin!.privateKey, startsWith('privkey:'));
      expect(assistant.createdAt, DateTime.utc(2026, 5, 6, 7, 8, 9));
      expect(assistant.plugin!.tunnelPort, defaultTunnelPort);
      expect(assistant.plugin!.forwardedPort, defaultForwardedPort);

      final reloaded = await AssistantLibrary(store: store).load();
      expect(reloaded.assistants, hasLength(1));
      expect(reloaded.byId('id-1')!.label, 'Desk');
      final decoded = jsonDecode(store.contents!) as Map<String, Object?>;
      expect(decoded['version'], 2);
    },
  );

  test('falls back to a default label', () async {
    await library.load();
    final assistant = await library.addPluginAssistant(
      address: _address,
      label: '   ',
    );
    expect(assistant.label, AssistantLibrary.defaultLabel);
  });

  test('keeps custom ports', () async {
    await library.load();
    final assistant = await library.addPluginAssistant(
      address: _address,
      label: 'Desk',
      tunnelPort: 14000,
      forwardedPort: 0,
    );
    expect(assistant.plugin!.tunnelPort, 14000);
    expect(assistant.plugin!.forwardedPort, 0);
  });

  test('adds a direct assistant without inventing a token', () async {
    await library.load();
    final assistant = await library.addDirectAssistant(
      origin: Uri.parse('http://192.168.1.20:3080/'),
      label: 'Desk',
    );
    expect(assistant.kind, AssistantKind.direct);
    expect(assistant.direct!.origin.toString(), 'http://192.168.1.20:3080');
    expect(assistant.direct!.token, isNull);
  });

  test('selects, renames and removes assistants', () async {
    await library.load();
    final assistant = await library.addPluginAssistant(
      address: _address,
      label: 'Desk',
    );

    await library.selectAssistant(assistant.id);
    expect(library.book.selectedId, assistant.id);

    await library.updateAssistant(assistant.copyWith(label: 'Office'));
    expect(library.book.byId(assistant.id)!.label, 'Office');

    await library.touchAssistant(assistant.id);
    expect(library.book.byId(assistant.id)!.lastOpenedAt, isNotNull);

    await library.removeAssistant(assistant.id);
    expect(library.book.isEmpty, isTrue);
    expect(library.book.selectedId, isNull);
  });

  test('auto-open is exclusive across the library', () async {
    await library.load();
    final first = await library.addPluginAssistant(
      address: _address,
      label: 'Desk',
    );
    final second = await library.addDirectAssistant(
      origin: Uri.parse('http://host:3080'),
      label: 'Shelf',
    );
    await library.setAutoOpen(first.id, open: true);
    await library.setAutoOpen(second.id, open: true);
    expect(library.book.autoOpen!.id, second.id);
    expect(library.book.byId(first.id)!.autoOpen, isFalse);
    await library.setAutoOpen(second.id, open: false);
    expect(library.book.autoOpen, isNull);
  });

  test('allows exactly one local deployment and keeps its config', () async {
    await library.load();
    final local = await library.addLocalAssistant(
      label: 'Local DSH',
      config: _config(),
    );
    expect(local.kind, AssistantKind.local);
    expect(library.book.local!.distroId, 'host');
    expect(library.book.localAssistant!.id, local.id);
    expect(library.book.hasLocal, isTrue);

    await expectLater(
      library.addLocalAssistant(label: 'Another', config: _config()),
      throwsA(isA<LocalLimitException>()),
    );
  });

  test('removing the local assistant forgets the environment', () async {
    await library.load();
    final local = await library.addLocalAssistant(
      label: 'Local DSH',
      config: _config(),
    );
    await library.removeAssistant(local.id);
    expect(library.book.local, isNull);
    expect(library.book.hasLocal, isFalse);
  });

  test('setLocalEnvironment replaces the stored config', () async {
    await library.load();
    await library.addLocalAssistant(label: 'Local DSH', config: _config());
    await library.setLocalEnvironment(
      _config(distroId: 'ubuntu-26.04.1').copyWith(port: 3090),
    );
    expect(library.book.local!.distroId, 'ubuntu-26.04.1');
    expect(library.book.local!.port, 3090);
  });

  test('a damaged document is reported, not silently dropped', () async {
    store.contents = 'not json at all';
    await expectLater(library.load(), throwsA(isA<BookFormatException>()));
  });

  test(
    'a stored book with a future version still loads known fields',
    () async {
      store.contents = jsonEncode({
        'version': 9,
        'assistants': [
          {
            'id': 'a',
            'label': 'Kept',
            'kind': 'plugin',
            'plugin': {
              'address': _address,
              'private_key': 'privkey:1',
              'public_key': 'nodekey:2',
            },
            'created_at': '2026-01-01T00:00:00Z',
            'future_field': true,
          },
        ],
      });
      await library.load();
      expect(library.book.byId('a')!.label, 'Kept');
    },
  );

  test('migrates a version 1 servers document on load', () async {
    store.contents = jsonEncode({
      'version': 1,
      'servers': [
        {
          'id': 'old',
          'label': 'Old',
          'address': _address,
          'private_key': 'privkey:1',
          'public_key': 'nodekey:2',
          'created_at': '2026-01-01T00:00:00Z',
        },
      ],
      'selected_id': 'old',
    });
    await library.load();
    expect(library.book.byId('old')!.kind, AssistantKind.plugin);
    expect(library.book.selectedId, 'old');
  });

  test('replaceAll resets the book', () async {
    await library.load();
    await library.addPluginAssistant(address: _address, label: 'Desk');
    await library.replaceAll(AssistantBook.empty);
    expect(library.book.isEmpty, isTrue);
    expect(store.contents, isNotNull);
  });
  test('serializes concurrent mutations instead of losing one', () async {
    final gated = _GatedStore();
    final serial = AssistantLibrary(
      store: gated,
      generator: () =>
          (privateKey: 'privkey:${'0' * 64}', publicKey: 'nodekey:${'1' * 64}'),
      idGenerator: () => 'id-${++idCounter}',
      clock: () => DateTime.utc(2026, 5, 6, 7, 8, 9),
    );
    await serial.load();

    final plugin = serial.addPluginAssistant(address: _address, label: 'Desk');
    final direct = serial.addDirectAssistant(
      origin: Uri.parse('http://127.0.0.1:3080'),
      label: 'Direct',
    );
    // Let the first write reach the gate; without the queue the second
    // mutation would already have snapshotted the empty book.
    await Future<void>.delayed(Duration.zero);
    gated.gate.complete();
    await plugin;
    await direct;

    expect(serial.book.assistants, hasLength(2));
    expect(
      serial.book.assistants.map((a) => a.label),
      containsAll(['Desk', 'Direct']),
    );
    expect(gated.writes, 2);
  });
}
