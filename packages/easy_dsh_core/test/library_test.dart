// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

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

const String _address = 'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3';

void main() {
  late MemoryStore store;
  late ServerLibrary library;

  setUp(() {
    store = MemoryStore();
    library = ServerLibrary(
      store: store,
      generator: () =>
          (privateKey: 'privkey:${'0' * 64}', publicKey: 'nodekey:${'1' * 64}'),
      idGenerator: () => 'id-1',
      clock: () => DateTime.utc(2026, 5, 6, 7, 8, 9),
    );
  });

  test('starts empty when nothing was stored', () async {
    expect(await library.load(), isA<ServerBook>());
    expect(library.book.isEmpty, isTrue);
  });

  test('adds a server with a generated identity and persists it', () async {
    await library.load();
    final server = await library.addServer(address: _address, label: 'Desk');
    expect(server.id, 'id-1');
    expect(server.address, _address);
    expect(server.publicKey, startsWith('nodekey:'));
    expect(server.privateKey, startsWith('privkey:'));
    expect(server.createdAt, DateTime.utc(2026, 5, 6, 7, 8, 9));
    expect(server.tunnelPort, defaultTunnelPort);
    expect(server.forwardedPort, defaultForwardedPort);

    final reloaded = await ServerLibrary(store: store).load();
    expect(reloaded.servers, hasLength(1));
    expect(reloaded.byId('id-1')!.label, 'Desk');
  });

  test('falls back to a default label', () async {
    await library.load();
    final server = await library.addServer(address: _address, label: '   ');
    expect(server.label, ServerLibrary.defaultLabel);
  });

  test('keeps custom ports', () async {
    await library.load();
    final server = await library.addServer(
      address: _address,
      label: 'Desk',
      tunnelPort: 14000,
      forwardedPort: 0,
    );
    expect(server.tunnelPort, 14000);
    expect(server.forwardedPort, 0);
  });

  test('selects, renames and removes servers', () async {
    await library.load();
    final server = await library.addServer(address: _address, label: 'Desk');

    await library.selectServer(server.id);
    expect(library.book.selectedId, server.id);

    await library.updateServer(server.copyWith(label: 'Office'));
    expect(library.book.byId(server.id)!.label, 'Office');

    await library.touchServer(server.id);
    expect(library.book.byId(server.id)!.lastOpenedAt, isNotNull);

    await library.removeServer(server.id);
    expect(library.book.isEmpty, isTrue);
    expect(library.book.selectedId, isNull);
  });

  test('a damaged document is reported, not silently dropped', () async {
    store.contents = 'not json at all';
    await expectLater(library.load(), throwsA(isA<BookFormatException>()));
  });

  test(
    'a stored book with a future version still loads known fields',
    () async {
      store.contents = jsonEncode({
        'version': 2,
        'servers': [
          {
            'id': 'a',
            'label': 'Kept',
            'address': _address,
            'private_key': 'privkey:1',
            'public_key': 'nodekey:2',
            'created_at': '2026-01-01T00:00:00Z',
            'future_field': true,
          },
        ],
      });
      await library.load();
      expect(library.book.byId('a')!.label, 'Kept');
    },
  );

  test('replaceAll resets the book', () async {
    await library.load();
    await library.addServer(address: _address, label: 'Desk');
    await library.replaceAll(ServerBook.empty);
    expect(library.book.isEmpty, isTrue);
    expect(store.contents, isNotNull);
  });
}
