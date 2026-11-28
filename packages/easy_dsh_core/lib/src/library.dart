// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:math';

import 'package:libtailcat/libtailcat.dart';

import 'model.dart';

/// Where the book of servers is kept. The app writes it to a private file;
/// tests keep it in memory.
abstract interface class BookStore {
  /// The stored document, or null when nothing was saved yet.
  Future<String?> read();

  /// Replaces the stored document.
  Future<void> write(String contents);
}

/// A generated client identity.
typedef KeyPair = ({String privateKey, String publicKey});

/// Produces a fresh client identity. Defaults to the tailcat library, so the
/// key the server allowlists is one the tunnel will really present.
typedef KeyPairGenerator = KeyPair Function();

/// Produces a stable, non-secret id for a server.
typedef IdGenerator = String Function();

/// The stored servers, with the mutations the app needs. Every mutation is
/// persisted before it returns.
final class ServerLibrary {
  /// Creates a library over a book store, with injectable identity, clock and
  /// id sources for tests.
  ServerLibrary({
    required this._store,
    KeyPairGenerator? generator,
    IdGenerator? idGenerator,
    DateTime Function()? clock,
  }) : _generator = generator ?? _generateIdentity,
       _idGenerator = idGenerator ?? _randomId,
       _clock = clock ?? DateTime.now;

  final BookStore _store;
  final KeyPairGenerator _generator;
  final IdGenerator _idGenerator;
  final DateTime Function() _clock;

  ServerBook _book = ServerBook.empty;

  /// The current book; [load] must have run.
  ServerBook get book => _book;

  /// Reads the stored book. Throws [BookFormatException] when the document
  /// exists but cannot be understood, so the app can offer a reset instead of
  /// silently forgetting servers.
  Future<ServerBook> load() async {
    final raw = await _store.read();
    if (raw == null || raw.trim().isEmpty) {
      return _book = ServerBook.empty;
    }
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException catch (error) {
      throw BookFormatException(
        'the stored book is not JSON: ${error.message}',
      );
    }
    try {
      _book = ServerBook.fromJson(json);
    } on FormatException catch (error) {
      throw BookFormatException('the stored book is damaged: ${error.message}');
    }
    return _book;
  }

  /// Adds a server with a fresh client identity. The address must already
  /// have been read by `Invite.parse`.
  Future<SavedServer> addServer({
    required String address,
    required String label,
    int tunnelPort = defaultTunnelPort,
    int forwardedPort = defaultForwardedPort,
  }) async {
    final identity = _generator();
    final server = SavedServer(
      id: _idGenerator(),
      label: label.trim().isEmpty ? defaultLabel : label.trim(),
      address: address,
      privateKey: identity.privateKey,
      publicKey: identity.publicKey,
      tunnelPort: tunnelPort,
      forwardedPort: forwardedPort,
      createdAt: _clock(),
    );
    await _persist(_book.replacing(server));
    return server;
  }

  /// Replaces [server] in the book.
  Future<void> updateServer(SavedServer server) =>
      _persist(_book.replacing(server));

  /// Forgets [id].
  Future<void> removeServer(String id) => _persist(_book.removing(id));

  /// Remembers which server was open; does not touch identities.
  Future<void> selectServer(String? id) => _persist(_book.selecting(id));

  /// Records that a tunnel to [id] came up, which sorts it to the top.
  Future<void> touchServer(String id) async {
    final server = _book.byId(id);
    if (server == null) return;
    await _persist(_book.replacing(server.copyWith(lastOpenedAt: _clock())));
  }

  /// Replaces the whole book, e.g. after a reset.
  Future<void> replaceAll(ServerBook book) => _persist(book);

  Future<void> _persist(ServerBook book) async {
    await _store.write(jsonEncode(book.toJson()));
    _book = book;
  }

  /// The label a server gets when the user does not name it.
  static const String defaultLabel = 'DeepSeek Harness';

  static KeyPair _generateIdentity() {
    final keys = TailcatKeys.generate();
    return (privateKey: keys.privateKey.reveal(), publicKey: keys.publicKey);
  }

  static final Random _random = Random.secure();

  static String _randomId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Thrown when the stored book exists but cannot be read.
final class BookFormatException implements Exception {
  /// Creates the exception with a short technical [message].
  const BookFormatException(this.message);

  /// A short technical description for logs and the reset screen.
  final String message;

  @override
  String toString() => 'BookFormatException: $message';
}
