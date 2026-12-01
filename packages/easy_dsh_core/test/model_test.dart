// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

const String _address = 'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3';
const String _privateKey =
    'privkey:00000000000000000000000000000000000000000000000000000000000000';
const String _publicKey =
    'nodekey:11111111111111111111111111111111111111111111111111111111111111';

DshAssistant _plugin({
  String id = 'a',
  String label = 'Studio Mac',
  int tunnelPort = defaultTunnelPort,
  int forwardedPort = defaultForwardedPort,
  DateTime? lastOpenedAt,
  bool autoOpen = false,
}) => DshAssistant(
  id: id,
  label: label,
  kind: AssistantKind.plugin,
  createdAt: DateTime.utc(2026),
  lastOpenedAt: lastOpenedAt,
  autoOpen: autoOpen,
  plugin: PluginLink(
    address: _address,
    privateKey: _privateKey,
    publicKey: _publicKey,
    tunnelPort: tunnelPort,
    forwardedPort: forwardedPort,
  ),
);

DshAssistant _direct({String id = 'b', Uri? origin, String? token}) =>
    DshAssistant(
      id: id,
      label: 'Desk',
      kind: AssistantKind.direct,
      createdAt: DateTime.utc(2026, 2),
      direct: DirectLink(
        origin: origin ?? Uri.parse('http://192.168.1.20:3080'),
        token: token,
      ),
    );

DshAssistant _local({String id = 'c'}) => DshAssistant(
  id: id,
  label: 'Local DSH',
  kind: AssistantKind.local,
  createdAt: DateTime.utc(2026, 3),
  local: const LocalLink(),
);

LocalEnvironmentConfig _config() => const LocalEnvironmentConfig(
  runtime: LocalRuntimeKind.host,
  distroId: 'host',
  port: 3080,
  env: [EnvVar(name: 'DSH_HOST', value: '127.0.0.1')],
);

void main() {
  group('PluginLink', () {
    test('round-trips through JSON and keeps the ports', () {
      final server = _plugin();
      final decoded = DshAssistant.fromJson(server.toJson());
      expect(decoded.id, 'a');
      expect(decoded.kind, AssistantKind.plugin);
      expect(decoded.plugin!.address, _address);
      expect(decoded.plugin!.privateKey, _privateKey);
      expect(decoded.plugin!.publicKey, _publicKey);
      expect(decoded.plugin!.tunnelPort, defaultTunnelPort);
      expect(decoded.plugin!.forwardedPort, defaultForwardedPort);
    });

    test('defaults the ports when the document predates them', () {
      final json = _plugin().toJson();
      final plugin = json['plugin']! as Map<String, Object?>;
      plugin
        ..remove('tunnel_port')
        ..remove('forwarded_port');
      final decoded = DshAssistant.fromJson(json);
      expect(decoded.plugin!.tunnelPort, defaultTunnelPort);
      expect(decoded.plugin!.forwardedPort, defaultForwardedPort);
    });

    test('rejects a missing address', () {
      final json = _plugin().toJson();
      (json['plugin']! as Map<String, Object?>).remove('address');
      expect(() => DshAssistant.fromJson(json), throwsFormatException);
    });

    test('rejects a port out of range', () {
      final json = _plugin().toJson();
      (json['plugin']! as Map<String, Object?>)['tunnel_port'] = 70000;
      expect(() => DshAssistant.fromJson(json), throwsFormatException);
    });

    test('never prints the address or the key', () {
      final text = '${_plugin()} ${_plugin().plugin}';
      expect(text, isNot(contains(_address)));
      expect(text, isNot(contains(_privateKey)));
    });
  });

  group('DirectLink', () {
    test('round-trips through JSON', () {
      final assistant = _direct(
        origin: Uri.parse('https://harness.example:8443/ui'),
        token: 'tok_123456789',
      );
      final decoded = DshAssistant.fromJson(assistant.toJson());
      expect(decoded.kind, AssistantKind.direct);
      expect(
        decoded.direct!.origin.toString(),
        'https://harness.example:8443/ui',
      );
      expect(decoded.direct!.token, 'tok_123456789');
      expect(decoded.direct!.authority, 'harness.example:8443');
      expect(decoded.addressLabel, 'harness.example:8443');
    });

    test('keeps a token out of the origin and out of toString', () {
      final link = DirectLink(
        origin: Uri.parse('http://127.0.0.1:3080'),
        token: 'secret-token-123',
      );
      expect(link.origin.query, isEmpty);
      expect(link.toString(), isNot(contains('secret-token-123')));
      expect(link.toJson()['token'], 'secret-token-123');
    });

    test('rejects a stored origin with a query or unsupported scheme', () {
      expect(
        () => DirectLink.fromJson({'base_url': 'http://host:3080/?token=abc'}),
        throwsFormatException,
      );
      expect(
        () => DirectLink.fromJson({'base_url': 'ftp://host/root'}),
        throwsFormatException,
      );
      expect(
        () => DirectLink.fromJson({'base_url': ' http://host '}),
        isNot(throwsFormatException),
      );
    });

    test('keeps one encoding for a percent-encoded path prefix', () {
      final parsed = parseDirectAddress(
        'https://app.example/%E5%B7%A5%E4%BD%9C%E5%8F%B0/?token=abc',
      );
      final link = DirectLink(origin: parsed.origin, token: parsed.token);
      final decoded = DirectLink.fromJson(link.toJson());

      expect(decoded.origin.path, '/%E5%B7%A5%E4%BD%9C%E5%8F%B0');
      expect(decoded.origin.toString(), isNot(contains('%25')));
      expect(decoded.launchUri.toString(), isNot(contains('%25')));
      expect(decoded.launchUri?.path, '/%E5%B7%A5%E4%BD%9C%E5%8F%B0');
    });

    test('normalizes a trailing slash in the origin', () {
      expect(
        DirectLink.normalizeOrigin(Uri.parse('http://host:3080/')).toString(),
        'http://host:3080',
      );
    });
  });

  group('DshAssistant', () {
    test('copyWith keeps the identity and the mode link', () {
      final renamed = _plugin().copyWith(label: 'Office');
      expect(renamed.id, 'a');
      expect(renamed.label, 'Office');
      expect(renamed.plugin!.address, _address);
      expect(renamed.kind, AssistantKind.plugin);
    });

    test('requires the link that matches the kind', () {
      final json = _plugin().toJson()
        ..['kind'] = 'direct'
        ..remove('direct');
      expect(() => DshAssistant.fromJson(json), throwsFormatException);
    });

    test('a missing last_opened_at stays null', () {
      final json = _plugin().toJson()..remove('last_opened_at');
      expect(DshAssistant.fromJson(json).lastOpenedAt, isNull);
    });

    test('a non-string timestamp is a damaged entry, not a TypeError', () {
      final json = _plugin().toJson()..['last_opened_at'] = 12;
      expect(() => DshAssistant.fromJson(json), throwsFormatException);
      final created = _plugin().toJson()..['created_at'] = false;
      expect(() => DshAssistant.fromJson(created), throwsFormatException);
    });

    test('local assistants carry a marker, not an address', () {
      final decoded = DshAssistant.fromJson(_local().toJson());
      expect(decoded.kind, AssistantKind.local);
      expect(decoded.local, isNotNull);
      expect(decoded.addressLabel, isEmpty);
    });
  });

  group('AssistantBook', () {
    test('decodes a stored book', () {
      final book = AssistantBook(
        assistants: [_plugin(), _direct()],
        selectedId: 'b',
      );
      final decoded = AssistantBook.fromJson(book.toJson());
      expect(decoded.assistants, hasLength(2));
      expect(decoded.selectedId, 'b');
      expect(decoded.selected!.kind, AssistantKind.direct);
      expect(decoded.toJson()['version'], 2);
    });

    test('migrates a version 1 book of servers', () {
      final json = {
        'version': 1,
        'servers': [
          {
            'id': 'old',
            'label': 'Old Mac',
            'address': _address,
            'private_key': _privateKey,
            'public_key': _publicKey,
            'created_at': '2026-01-01T00:00:00Z',
            'tunnel_port': 12000,
            'forwarded_port': 0,
          },
        ],
        'selected_id': 'old',
      };
      final book = AssistantBook.fromJson(json);
      final assistant = book.byId('old')!;
      expect(assistant.kind, AssistantKind.plugin);
      expect(assistant.label, 'Old Mac');
      expect(assistant.plugin!.tunnelPort, 12000);
      expect(assistant.plugin!.forwardedPort, 0);
      expect(book.selectedId, 'old');
    });

    test('drops damaged entries instead of hiding the rest', () {
      final json = AssistantBook(assistants: [_plugin(), _direct()]).toJson();
      (json['assistants']! as List<Object?>)[0] = {'id': 'broken'};
      final decoded = AssistantBook.fromJson(json);
      expect(decoded.assistants, hasLength(1));
      expect(decoded.byId('b'), isNotNull);
    });

    test('ignores a selected id that no longer exists', () {
      final book = AssistantBook(assistants: [_plugin()], selectedId: 'gone');
      expect(AssistantBook.fromJson(book.toJson()).selectedId, isNull);
    });

    test('byRecent sorts by last use, then by creation', () {
      final older = _plugin(id: 'older');
      final opened = _plugin(id: 'opened', lastOpenedAt: DateTime.utc(2026, 3));
      final created = _direct(id: 'newer');
      final book = AssistantBook(assistants: [opened, older, created]);
      expect(book.byRecent().first.id, 'opened');
      expect(book.byRecent().last.id, 'older');
    });

    test('replacing and removing keep the selected id coherent', () {
      final book = AssistantBook(assistants: [_plugin()], selectedId: 'a');
      expect(book.replacing(_plugin(label: 'New')).byId('a')!.label, 'New');
      expect(book.removing('a').selected, isNull);
    });

    test('removing the local assistant forgets the local environment', () {
      final book = AssistantBook(assistants: [_local()], local: _config());
      expect(book.hasLocal, isTrue);
      final removed = book.removing('c');
      expect(removed.assistants, isEmpty);
      expect(removed.local, isNull);
      expect(removed.hasLocal, isFalse);
    });

    test('auto-open is exclusive', () {
      final book = AssistantBook(assistants: [_plugin(), _direct()])
          .withAutoOpen('a', open: true);
      expect(book.autoOpen!.id, 'a');
      final moved = book.withAutoOpen('b', open: true);
      expect(moved.autoOpen!.id, 'b');
      expect(moved.byId('a')!.autoOpen, isFalse);
      expect(moved.withAutoOpen('b', open: false).autoOpen, isNull);
    });

    test('keeps the local config through a save', () {
      final book = AssistantBook(assistants: [_local()], local: _config());
      final decoded = AssistantBook.fromJson(book.toJson());
      expect(decoded.local!.runtime, LocalRuntimeKind.host);
      expect(decoded.local!.port, 3080);
      expect(decoded.local!.env, hasLength(1));
      expect(decoded.local!.environment, {'DSH_HOST': '127.0.0.1'});
    });

    test('selecting a missing id is allowed but selected stays null', () {
      final book = AssistantBook.empty.selecting('missing');
      expect(book.selected, isNull);
    });
  });
}
