// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'deployment.dart';

/// The port a DeepSeek Harness host's tailcat panel forwards to. The panel
/// prints `tailcat forward tc… 18080:13080`, so this is the far side.
const int defaultTunnelPort = 13080;

/// The local port a browser is pointed at, matching that same command line.
const int defaultForwardedPort = 18080;

/// How an assistant reaches its DeepSeek Harness. One entity, three ways:
/// the tailcat plugin, a plain HTTP(S) address, or a Harness that this device
/// runs itself.
enum AssistantKind {
  /// Through the tailcat remote-access plugin: an address, a client key and
  /// two ports.
  plugin,

  /// Straight to a `dsh web` origin on the LAN or the public internet.
  direct,

  /// A `dsh web` this device runs inside its own Linux environment.
  local,
}

/// The tailcat connection an assistant dials: the address the panel printed,
/// the client identity presented there, and the two ports of the tunnel.
final class PluginLink {
  /// Creates a plugin link.
  const PluginLink({
    required this.address,
    required this.privateKey,
    required this.publicKey,
    this.tunnelPort = defaultTunnelPort,
    this.forwardedPort = defaultForwardedPort,
  });

  /// Decodes a stored link. Throws [FormatException] when unusable.
  factory PluginLink.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('a plugin link must be a JSON object');
    }
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('missing or empty "$key"');
      }
      return value;
    }

    int port(String key) {
      final value = json[key];
      if (value == null) {
        return key == 'tunnel_port' ? defaultTunnelPort : defaultForwardedPort;
      }
      if (value is! int || value < 0 || value > 65535) {
        throw FormatException('invalid "$key"');
      }
      if (key == 'tunnel_port' && value == 0) {
        throw const FormatException('invalid "tunnel_port"');
      }
      return value;
    }

    return PluginLink(
      address: requiredString('address'),
      privateKey: requiredString('private_key'),
      publicKey: requiredString('public_key'),
      tunnelPort: port('tunnel_port'),
      forwardedPort: port('forwarded_port'),
    );
  }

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

  /// A copy with the ports replaced.
  PluginLink copyWith({int? tunnelPort, int? forwardedPort}) => PluginLink(
    address: address,
    privateKey: privateKey,
    publicKey: publicKey,
    tunnelPort: tunnelPort ?? this.tunnelPort,
    forwardedPort: forwardedPort ?? this.forwardedPort,
  );

  /// Encodes the link for storage. Contains secrets.
  Map<String, Object?> toJson() => {
    'address': address,
    'private_key': privateKey,
    'public_key': publicKey,
    'tunnel_port': tunnelPort,
    'forwarded_port': forwardedPort,
  };

  @override
  String toString() => 'PluginLink($tunnelPort->$forwardedPort, <redacted>)';
}

/// A direct connection: the origin `dsh web` serves, plus the launch token
/// from the URL it printed.
///
/// The token is a process credential. It is kept because the first browser
/// request has to exchange it for the session cookie the WebView then carries;
/// it is never shown in full and never logged.
final class DirectLink {
  /// Creates a direct link.
  const DirectLink({required this.origin, this.token});

  /// Decodes a stored link. Throws [FormatException] when unusable.
  factory DirectLink.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('a direct link must be a JSON object');
    }
    final raw = json['base_url'];
    if (raw is! String || raw.trim().isEmpty) {
      throw const FormatException('missing "base_url"');
    }
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !isUsableOrigin(uri)) {
      throw const FormatException('invalid "base_url"');
    }
    final token = switch (json['token']) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    return DirectLink(origin: normalizeOrigin(uri), token: token);
  }

  /// The server origin: scheme, host, optional port and path prefix, never a
  /// query, fragment or user info.
  final Uri origin;

  /// The launch token from the printed URL, when one was provided.
  final String? token;

  /// Whether [uri] can be a direct origin.
  static bool isUsableOrigin(Uri uri) =>
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.query.isEmpty &&
      uri.fragment.isEmpty;

  /// Drops a trailing slash from a path prefix, and the path entirely when it
  /// is just `/`.
  static Uri normalizeOrigin(Uri uri) {
    final path = uri.path == '/' || uri.path.isEmpty ? '' : uri.path;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    );
  }

  /// The origin the WebView opens on the first visit: the token is appended as
  /// the query `dsh web` expects, or null when no token was stored.
  Uri? get launchUri {
    final launchToken = token;
    if (launchToken == null) return null;
    // The token belongs on the root index request; a bare origin has no path,
    // so the launch URL is `/?token=…` and not `?token=…`.
    return origin.replace(
      path: origin.path.isEmpty ? '/' : origin.path,
      queryParameters: {'token': launchToken},
    );
  }

  /// `host[:port]`; the path prefix, when there is one, is kept separate by
  /// the UI so the authority column stays one width.
  String get authority =>
      origin.hasPort ? '${origin.host}:${origin.port}' : origin.host;

  /// A copy with a replaced token; an empty token clears it.
  DirectLink withToken(String? value) => DirectLink(
    origin: origin,
    token: value == null || value.trim().isEmpty ? null : value.trim(),
  );

  /// A copy with a replaced origin.
  DirectLink withOrigin(Uri value) =>
      DirectLink(origin: normalizeOrigin(value), token: token);

  /// Encodes the link for storage. Contains the launch token.
  Map<String, Object?> toJson() => {
    'base_url': origin.toString(),
    if (token != null) 'token': token,
  };

  @override
  String toString() =>
      'DirectLink($authority, token: ${token == null ? 'none' : '<redacted>'})';
}

/// The marker that an assistant is the one local deployment this device has.
///
/// The environment itself — runtime, distribution, port and environment
/// variables — lives in [AssistantBook.local], because there is exactly one of
/// it in this version, no matter how the assistant is named.
final class LocalLink {
  /// Creates a local marker.
  const LocalLink({this.environmentId = 'local'});

  /// Decodes a stored marker.
  factory LocalLink.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('a local link must be a JSON object');
    }
    final id = switch (json['environment']) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => 'local',
    };
    return LocalLink(environmentId: id);
  }

  /// The environment this assistant points at; `local` in version 2.
  final String environmentId;

  /// Encodes the marker for storage.
  Map<String, Object?> toJson() => {'environment': environmentId};
}

/// One DeepSeek Harness the app knows how to reach: where it runs, what it is
/// called, and whether it opens when the app starts.
final class DshAssistant {
  /// Creates an assistant. Exactly one of [plugin], [direct] and [local] must
  /// match [kind]; [DshAssistant.fromJson] enforces the same rule.
  const DshAssistant({
    required this.id,
    required this.label,
    required this.kind,
    required this.createdAt,
    this.plugin,
    this.direct,
    this.local,
    this.lastOpenedAt,
    this.autoOpen = false,
  });

  /// Decodes a stored assistant. Throws [FormatException] when the entry or
  /// its mode-specific block is unusable.
  factory DshAssistant.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('an assistant must be a JSON object');
    }
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('missing or empty "$key"');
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

    final kind = switch (json['kind']) {
      'plugin' => AssistantKind.plugin,
      'direct' => AssistantKind.direct,
      'local' => AssistantKind.local,
      _ => throw const FormatException('unknown "kind"'),
    };
    final plugin = switch (json['plugin']) {
      final Object value => PluginLink.fromJson(value),
      _ => null,
    };
    final direct = switch (json['direct']) {
      final Object value => DirectLink.fromJson(value),
      _ => null,
    };
    final local = switch (json['local']) {
      final Object value => LocalLink.fromJson(value),
      _ => null,
    };
    final matches =
        (kind == AssistantKind.plugin && plugin != null) ||
        (kind == AssistantKind.direct && direct != null) ||
        (kind == AssistantKind.local && local != null);
    if (!matches) {
      throw FormatException('a ${kind.name} assistant is missing its link');
    }
    return DshAssistant(
      id: requiredString('id'),
      label: requiredString('label'),
      kind: kind,
      createdAt: time('created_at', required: true),
      lastOpenedAt: time('last_opened_at', required: false),
      autoOpen: json['auto_open'] == true,
      plugin: plugin,
      direct: direct,
      local: local,
    );
  }

  /// Stable identifier, random per assistant, never secret.
  final String id;

  /// What the user calls this assistant.
  final String label;

  /// How it reaches its Harness.
  final AssistantKind kind;

  /// The tailcat link, for [AssistantKind.plugin].
  final PluginLink? plugin;

  /// The direct link, for [AssistantKind.direct].
  final DirectLink? direct;

  /// The local marker, for [AssistantKind.local].
  final LocalLink? local;

  /// When the assistant was added.
  final DateTime createdAt;

  /// When the Harness was last reached, for sorting.
  final DateTime? lastOpenedAt;

  /// Whether the app opens this assistant when it starts. At most one
  /// assistant has this set; see [AssistantBook.withAutoOpen].
  final bool autoOpen;

  /// A display address for the list: the tailcat tail, the host and port, or
  /// the local platform. Never the secret parts.
  String get addressLabel => switch (kind) {
    AssistantKind.plugin => plugin == null ? '' : plugin!.address,
    AssistantKind.direct => direct?.authority ?? '',
    AssistantKind.local => '',
  };

  /// A copy with the given fields replaced. [clearLastOpenedAt] exists because
  /// a copy cannot otherwise tell "leave it" from "clear it".
  DshAssistant copyWith({
    String? label,
    PluginLink? plugin,
    DirectLink? direct,
    LocalLink? local,
    DateTime? lastOpenedAt,
    bool clearLastOpenedAt = false,
    bool? autoOpen,
  }) => DshAssistant(
    id: id,
    label: label ?? this.label,
    kind: kind,
    plugin: plugin ?? this.plugin,
    direct: direct ?? this.direct,
    local: local ?? this.local,
    createdAt: createdAt,
    lastOpenedAt: clearLastOpenedAt
        ? null
        : (lastOpenedAt ?? this.lastOpenedAt),
    autoOpen: autoOpen ?? this.autoOpen,
  );

  /// Encodes the assistant for storage. Contains secrets.
  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'kind': kind.name,
    'created_at': createdAt.toUtc().toIso8601String(),
    if (lastOpenedAt != null)
      'last_opened_at': lastOpenedAt!.toUtc().toIso8601String(),
    if (autoOpen) 'auto_open': true,
    if (plugin != null) 'plugin': plugin!.toJson(),
    if (direct != null) 'direct': direct!.toJson(),
    if (local != null) 'local': local!.toJson(),
  };

  @override
  bool operator ==(Object other) => other is DshAssistant && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'DshAssistant($id, $label, ${kind.name}'
      '${plugin == null ? '' : ', ${plugin!.tunnelPort}'}'
      '${direct == null ? '' : ', ${direct!.authority}'}'
      '${autoOpen ? ', auto-open' : ''})';
}

/// Everything Easy DSH remembers: the assistants it may reach, which one was
/// open last, and the single local environment.
final class AssistantBook {
  /// Creates a book.
  const AssistantBook({
    this.assistants = const [],
    this.selectedId,
    this.local,
  });

  /// Decodes a book. Version 1 documents (a list of `servers`) are migrated:
  /// every saved server becomes a plugin assistant with the same id, label,
  /// keys and ports. Throws [FormatException] when the document is unusable.
  factory AssistantBook.fromJson(Object? json) {
    if (json == null) return empty;
    if (json is! Map<String, Object?>) {
      throw const FormatException('the book must be a JSON object');
    }
    final migrated = json['assistants'] == null && json['servers'] != null;
    final rawAssistants = migrated ? json['servers'] : json['assistants'];
    if (rawAssistants != null && rawAssistants is! List<Object?>) {
      throw FormatException(
        '"${migrated ? 'servers' : 'assistants'}" must be a list',
      );
    }
    final entries = rawAssistants is List<Object?>
        ? rawAssistants
        : const <Object?>[];
    final assistants = <DshAssistant>[];
    for (final entry in entries) {
      try {
        assistants.add(
          migrated ? _migrateServer(entry) : DshAssistant.fromJson(entry),
        );
      } on FormatException {
        // One damaged entry must not hide the others; a later save drops it.
        continue;
      }
    }
    final ids = {for (final assistant in assistants) assistant.id};
    final selectedId = switch (json['selected_id']) {
      final String value when ids.contains(value) => value,
      _ => null,
    };
    final local = switch (json['local']) {
      final Object value => LocalEnvironmentConfig.fromJson(value),
      _ => null,
    };
    return AssistantBook(
      assistants: List.unmodifiable(assistants),
      selectedId: selectedId,
      local: local,
    );
  }

  /// A book with nothing in it.
  static const empty = AssistantBook();

  /// The assistants, in the order they were added.
  final List<DshAssistant> assistants;

  /// The assistant that was open when the app last ran, if it still exists.
  final String? selectedId;

  /// The one local environment, when the user created it.
  final LocalEnvironmentConfig? local;

  /// Whether there is nothing to dial yet.
  bool get isEmpty => assistants.isEmpty;

  /// The selected assistant, if any.
  DshAssistant? get selected {
    final id = selectedId;
    return id == null ? null : byId(id);
  }

  /// The assistant the app should open at launch, if any.
  DshAssistant? get autoOpen {
    for (final assistant in assistants) {
      if (assistant.autoOpen) return assistant;
    }
    return null;
  }

  /// The local assistant, if the user created one.
  DshAssistant? get localAssistant {
    for (final assistant in assistants) {
      if (assistant.kind == AssistantKind.local) return assistant;
    }
    return null;
  }

  /// Whether this device already has a local deployment record.
  bool get hasLocal => localAssistant != null || local != null;

  /// The assistant with [id], if any.
  DshAssistant? byId(String id) {
    for (final assistant in assistants) {
      if (assistant.id == id) return assistant;
    }
    return null;
  }

  /// Assistants by most recently opened, then most recently added.
  List<DshAssistant> byRecent() {
    final sorted = [...assistants];
    sorted.sort((a, b) {
      final aTime = a.lastOpenedAt ?? a.createdAt;
      final bTime = b.lastOpenedAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });
    return List.unmodifiable(sorted);
  }

  /// Replaces one assistant in place, or appends it.
  AssistantBook replacing(DshAssistant assistant) {
    final next = assistants.any((existing) => existing.id == assistant.id)
        ? [
            for (final existing in assistants)
              existing.id == assistant.id ? assistant : existing,
          ]
        : [...assistants, assistant];
    return AssistantBook(
      assistants: List.unmodifiable(next),
      selectedId: selectedId,
      local: local,
    );
  }

  /// Drops [id] and forgets it as the selected assistant. Dropping the local
  /// assistant also forgets the local environment, which belonged to it.
  AssistantBook removing(String id) {
    final removed = byId(id);
    return AssistantBook(
      assistants: List.unmodifiable(
        assistants.where((assistant) => assistant.id != id),
      ),
      selectedId: selectedId == id ? null : selectedId,
      local: removed?.kind == AssistantKind.local ? null : local,
    );
  }

  /// Marks [id] as the assistant that was open.
  AssistantBook selecting(String? id) =>
      AssistantBook(assistants: assistants, selectedId: id, local: local);

  /// Sets [autoOpen] on [id] and clears it everywhere else: the app shows one
  /// Harness at a time, so "open at launch" is exclusive.
  AssistantBook withAutoOpen(String id, {required bool open}) => AssistantBook(
    assistants: List.unmodifiable([
      for (final assistant in assistants)
        assistant.copyWith(autoOpen: assistant.id == id && open),
    ]),
    selectedId: selectedId,
    local: local,
  );

  /// Replaces the local deployment config; null forgets it.
  AssistantBook withLocal(LocalEnvironmentConfig? config) => AssistantBook(
    assistants: assistants,
    selectedId: selectedId,
    local: config,
  );

  /// Encodes the book for storage. Contains secrets.
  Map<String, Object?> toJson() => {
    'version': 2,
    'assistants': [for (final assistant in assistants) assistant.toJson()],
    if (selectedId != null) 'selected_id': selectedId,
    if (local != null) 'local': local!.toJson(),
  };

  @override
  String toString() => 'AssistantBook(${assistants.length} assistants)';

  /// Turns one version 1 server entry into a plugin assistant.
  static DshAssistant _migrateServer(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('a server must be a JSON object');
    }
    final id = json['id'];
    final label = json['label'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('missing "id"');
    }
    if (label is! String || label.trim().isEmpty) {
      throw const FormatException('missing "label"');
    }
    final createdAt = DateTime.tryParse(json['created_at'] as String? ?? '');
    if (createdAt == null) {
      throw const FormatException('missing "created_at"');
    }
    final lastOpened = DateTime.tryParse(
      json['last_opened_at'] as String? ?? '',
    );
    return DshAssistant(
      id: id,
      label: label,
      kind: AssistantKind.plugin,
      createdAt: createdAt,
      lastOpenedAt: lastOpened,
      plugin: PluginLink.fromJson({
        'address': json['address'],
        'private_key': json['private_key'],
        'public_key': json['public_key'],
        if (json['tunnel_port'] != null) 'tunnel_port': json['tunnel_port'],
        if (json['forwarded_port'] != null)
          'forwarded_port': json['forwarded_port'],
      }),
    );
  }
}
