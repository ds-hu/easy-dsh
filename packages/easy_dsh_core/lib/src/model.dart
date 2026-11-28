// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

/// The port a DeepSeek Harness host's tailcat panel forwards to. The panel
/// prints `tailcat forward tc… 18080:13080`, so this is the far side.
const int defaultTunnelPort = 13080;

/// The local port a browser is pointed at, matching that same command line.
const int defaultForwardedPort = 18080;

/// One tailcat server the client knows: the address to dial, the identity it
/// presents there, and the two ports that make a browser reach it.
final class SavedServer {
  /// Creates a saved server.
  const SavedServer({
    required this.id,
    required this.label,
    required this.address,
    required this.privateKey,
    required this.publicKey,
    required this.createdAt,
    this.tunnelPort = defaultTunnelPort,
    this.forwardedPort = defaultForwardedPort,
    this.lastOpenedAt,
  });

  /// Decodes a stored server. Throws [FormatException] when the document is
  /// not one this version understands.
  factory SavedServer.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('a server must be a JSON object');
    }
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('missing or empty "$key"');
      }
      return value;
    }

    int port(String key, {required bool allowZero}) {
      final value = json[key];
      if (value == null) {
        return key == 'tunnel_port' ? defaultTunnelPort : defaultForwardedPort;
      }
      if (value is! int || value < (allowZero ? 0 : 1) || value > 65535) {
        throw FormatException('invalid "$key"');
      }
      return value;
    }

    DateTime time(String key, {required bool required}) {
      final value = json[key];
      if (value == null) {
        if (required) throw FormatException('missing "$key"');
        return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      }
      final parsed = DateTime.tryParse(value as String? ?? '');
      if (parsed == null) throw FormatException('invalid "$key"');
      return parsed;
    }

    return SavedServer(
      id: requiredString('id'),
      label: requiredString('label'),
      address: requiredString('address'),
      privateKey: requiredString('private_key'),
      publicKey: requiredString('public_key'),
      tunnelPort: port('tunnel_port', allowZero: false),
      forwardedPort: port('forwarded_port', allowZero: true),
      createdAt: time('created_at', required: true),
      lastOpenedAt: time('last_opened_at', required: false),
    );
  }

  /// Stable identifier, random per server, never secret.
  final String id;

  /// What the user calls this server.
  final String label;

  /// The server's tailcat address. Secret: a capability.
  final String address;

  /// The client node key presented to this server. Secret.
  final String privateKey;

  /// The public half of [privateKey]; the server owner adds it to an
  /// allowlist. Not secret.
  final String publicKey;

  /// The virtual port the DeepSeek Harness door listens on.
  final int tunnelPort;

  /// The loopback port the browser is pointed at; 0 means "pick a free one".
  final int forwardedPort;

  /// When the server was added.
  final DateTime createdAt;

  /// When the tunnel last came up, for sorting.
  final DateTime? lastOpenedAt;

  /// The browser URL once the forwarder is listening.
  Uri localUri(int port) => Uri(scheme: 'http', host: '127.0.0.1', port: port);

  /// A copy with the given fields replaced.
  SavedServer copyWith({
    String? label,
    String? address,
    String? privateKey,
    String? publicKey,
    int? tunnelPort,
    int? forwardedPort,
    DateTime? lastOpenedAt,
  }) => SavedServer(
    id: id,
    label: label ?? this.label,
    address: address ?? this.address,
    privateKey: privateKey ?? this.privateKey,
    publicKey: publicKey ?? this.publicKey,
    tunnelPort: tunnelPort ?? this.tunnelPort,
    forwardedPort: forwardedPort ?? this.forwardedPort,
    createdAt: createdAt,
    lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
  );

  /// Encodes the server for storage. Contains secrets.
  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'address': address,
    'private_key': privateKey,
    'public_key': publicKey,
    'tunnel_port': tunnelPort,
    'forwarded_port': forwardedPort,
    'created_at': createdAt.toUtc().toIso8601String(),
    if (lastOpenedAt != null)
      'last_opened_at': lastOpenedAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) => other is SavedServer && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'SavedServer($id, $label, tunnelPort: $tunnelPort, <redacted>)';
}

/// Everything Easy DSH remembers: the servers it may dial, and which one was
/// open last.
final class ServerBook {
  /// Creates a book.
  const ServerBook({this.servers = const [], this.selectedId});

  /// Decodes a book. Throws [FormatException] when the document is unusable.
  factory ServerBook.fromJson(Object? json) {
    if (json == null) return empty;
    if (json is! Map<String, Object?>) {
      throw const FormatException('the book must be a JSON object');
    }
    final rawServers = json['servers'];
    if (rawServers != null && rawServers is! List<Object?>) {
      throw const FormatException('"servers" must be a list');
    }
    final rawEntries = rawServers is List<Object?>
        ? rawServers
        : const <Object?>[];
    final servers = <SavedServer>[];
    for (final entry in rawEntries) {
      try {
        servers.add(SavedServer.fromJson(entry));
      } on FormatException {
        // One damaged entry must not hide the others; a later save drops it.
        continue;
      }
    }
    final selectedId = switch (json['selected_id']) {
      final String value when servers.any((server) => server.id == value) =>
        value,
      _ => null,
    };
    return ServerBook(
      servers: List.unmodifiable(servers),
      selectedId: selectedId,
    );
  }

  /// A book with no servers.
  static const empty = ServerBook();

  /// The servers, in the order they were added.
  final List<SavedServer> servers;

  /// The server that was open when the app last ran, if it still exists.
  final String? selectedId;

  /// Whether there is nothing to dial yet.
  bool get isEmpty => servers.isEmpty;

  /// The selected server, if any.
  SavedServer? get selected {
    final id = selectedId;
    return id == null ? null : byId(id);
  }

  /// The server with [id], if any.
  SavedServer? byId(String id) {
    for (final server in servers) {
      if (server.id == id) return server;
    }
    return null;
  }

  /// Servers by most recently opened, then most recently added.
  List<SavedServer> byRecent() {
    final sorted = [...servers];
    sorted.sort((a, b) {
      final aTime = a.lastOpenedAt ?? a.createdAt;
      final bTime = b.lastOpenedAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });
    return List.unmodifiable(sorted);
  }

  /// Replaces one server in place, or appends it.
  ServerBook replacing(SavedServer server) {
    final next = servers.any((existing) => existing.id == server.id)
        ? [
            for (final existing in servers)
              existing.id == server.id ? server : existing,
          ]
        : [...servers, server];
    return ServerBook(servers: List.unmodifiable(next), selectedId: selectedId);
  }

  /// Drops [id] and forgets it as the selected server.
  ServerBook removing(String id) => ServerBook(
    servers: List.unmodifiable(servers.where((server) => server.id != id)),
    selectedId: selectedId == id ? null : selectedId,
  );

  /// Marks [id] as the server that was open.
  ServerBook selecting(String? id) =>
      ServerBook(servers: servers, selectedId: id);

  /// Encodes the book for storage. Contains secrets.
  Map<String, Object?> toJson() => {
    'version': 1,
    'servers': [for (final server in servers) server.toJson()],
    if (selectedId != null) 'selected_id': selectedId,
  };

  @override
  String toString() => 'ServerBook(${servers.length} servers)';
}
