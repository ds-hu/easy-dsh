// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

const String _address = 'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3';
const String _privateKey =
    'privkey:00000000000000000000000000000000000000000000000000000000000000';
const String _publicKey =
    'nodekey:11111111111111111111111111111111111111111111111111111111111111';

SavedServer _server({
  String id = 'a',
  String label = 'Studio Mac',
  int tunnelPort = defaultTunnelPort,
  int forwardedPort = defaultForwardedPort,
  DateTime? lastOpenedAt,
}) => SavedServer(
  id: id,
  label: label,
  address: _address,
  privateKey: _privateKey,
  publicKey: _publicKey,
  tunnelPort: tunnelPort,
  forwardedPort: forwardedPort,
  createdAt: DateTime.utc(2026, 1, 1),
  lastOpenedAt: lastOpenedAt,
);

void main() {
  group('SavedServer', () {
    test('round-trips through JSON', () {
      final server = _server(lastOpenedAt: DateTime.utc(2026, 2, 3, 4, 5));
      final decoded = SavedServer.fromJson(server.toJson());
      expect(decoded.id, server.id);
      expect(decoded.label, server.label);
      expect(decoded.address, server.address);
      expect(decoded.privateKey, server.privateKey);
      expect(decoded.publicKey, server.publicKey);
      expect(decoded.tunnelPort, defaultTunnelPort);
      expect(decoded.forwardedPort, defaultForwardedPort);
      expect(decoded.createdAt, server.createdAt);
      expect(decoded.lastOpenedAt, server.lastOpenedAt);
    });

    test('defaults the ports when the document predates them', () {
      final json = _server().toJson()
        ..remove('tunnel_port')
        ..remove('forwarded_port');
      final decoded = SavedServer.fromJson(json);
      expect(decoded.tunnelPort, defaultTunnelPort);
      expect(decoded.forwardedPort, defaultForwardedPort);
    });

    test('rejects a missing address', () {
      final json = _server().toJson()..remove('address');
      expect(() => SavedServer.fromJson(json), throwsFormatException);
    });

    test('rejects a port out of range', () {
      final json = _server().toJson()..['tunnel_port'] = 70000;
      expect(() => SavedServer.fromJson(json), throwsFormatException);
    });

    test('copyWith keeps the identity', () {
      final renamed = _server().copyWith(label: 'Office');
      expect(renamed.id, 'a');
      expect(renamed.label, 'Office');
      expect(renamed.address, _address);
    });

    test('never prints the address or the key', () {
      final text = _server().toString();
      expect(text, isNot(contains(_address)));
      expect(text, isNot(contains(_privateKey)));
    });
  });

  group('ServerBook', () {
    test('decodes a stored book', () {
      final book = ServerBook(
        servers: [
          _server(),
          _server(id: 'b'),
        ],
      );
      final decoded = ServerBook.fromJson(book.toJson());
      expect(decoded.servers, hasLength(2));
      expect(decoded.selectedId, isNull);
    });

    test('drops damaged entries instead of hiding the rest', () {
      final book = ServerBook(
        servers: [
          _server(),
          _server(id: 'b'),
        ],
      );
      final json = book.toJson();
      (json['servers']! as List<Object?>)[0] = {'id': 'broken'};
      expect(ServerBook.fromJson(json).servers, hasLength(1));
    });

    test('ignores a selected id that no longer exists', () {
      final book = ServerBook(servers: [_server()], selectedId: 'gone');
      expect(ServerBook.fromJson(book.toJson()).selectedId, isNull);
    });

    test('byRecent sorts by last use, then by creation', () {
      final older = _server(id: 'older');
      final opened = _server(id: 'opened', lastOpenedAt: DateTime.utc(2026, 3));
      final book = ServerBook(servers: [opened, older]);
      expect(book.byRecent().first.id, 'opened');
    });

    test('replacing and removing keep the selected id coherent', () {
      final book = ServerBook(servers: [_server()], selectedId: 'a');
      expect(book.replacing(_server(label: 'New')).byId('a')!.label, 'New');
      expect(book.removing('a').selected, isNull);
    });

    test('selecting a missing id is allowed but selected stays null', () {
      final book = ServerBook.empty.selecting('missing');
      expect(book.selected, isNull);
    });
  });
}
