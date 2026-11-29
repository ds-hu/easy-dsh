// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:math';

import 'package:libtailcat/libtailcat.dart';

import 'deployment.dart';
import 'model.dart';

/// Where the book of assistants is kept. The app writes it to a private file;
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

/// Produces a stable, non-secret id for an assistant.
typedef IdGenerator = String Function();

/// Thrown when a second local deployment is attempted. Version 2 keeps one
/// Linux environment and one workspace per device.
final class LocalLimitException implements Exception {
  /// Creates the exception.
  const LocalLimitException();

  @override
  String toString() => 'LocalLimitException: one local deployment per device';
}

/// The stored assistants, with the mutations the app needs. Every mutation is
/// persisted before it returns.
final class AssistantLibrary {
  /// Creates a library over a book store, with injectable identity, clock and
  /// id sources for tests.
  AssistantLibrary({
    required BookStore store,
    KeyPairGenerator? generator,
    IdGenerator? idGenerator,
    DateTime Function()? clock,
    // The store stays private: the library is the only writer.
    // ignore: prefer_initializing_formals
  }) : _store = store,
       _generator = generator ?? _generateIdentity,
       _idGenerator = idGenerator ?? _randomId,
       _clock = clock ?? DateTime.now;

  final BookStore _store;
  final KeyPairGenerator _generator;
  final IdGenerator _idGenerator;
  final DateTime Function() _clock;

  AssistantBook _book = AssistantBook.empty;

  /// The current book; [load] must have run.
  AssistantBook get book => _book;

  /// Reads the stored book. Throws [BookFormatException] when the document
  /// exists but cannot be understood, so the app can offer a reset instead of
  /// silently forgetting assistants.
  Future<AssistantBook> load() async {
    final raw = await _store.read();
    if (raw == null || raw.trim().isEmpty) {
      return _book = AssistantBook.empty;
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
      _book = AssistantBook.fromJson(json);
    } on FormatException catch (error) {
      throw BookFormatException('the stored book is damaged: ${error.message}');
    }
    return _book;
  }

  /// Adds a plugin assistant with a fresh client identity. The address must
  /// already have been read by `Invite.parse`.
  Future<DshAssistant> addPluginAssistant({
    required String address,
    required String label,
    int tunnelPort = defaultTunnelPort,
    int forwardedPort = defaultForwardedPort,
  }) async {
    final identity = _generator();
    final assistant = DshAssistant(
      id: _idGenerator(),
      label: _label(label),
      kind: AssistantKind.plugin,
      createdAt: _clock(),
      plugin: PluginLink(
        address: address,
        privateKey: identity.privateKey,
        publicKey: identity.publicKey,
        tunnelPort: tunnelPort,
        forwardedPort: forwardedPort,
      ),
    );
    await _persist(_book.replacing(assistant));
    return assistant;
  }

  /// Adds a direct assistant pointing at [origin].
  Future<DshAssistant> addDirectAssistant({
    required Uri origin,
    String? token,
    required String label,
  }) async {
    final assistant = DshAssistant(
      id: _idGenerator(),
      label: _label(label),
      kind: AssistantKind.direct,
      createdAt: _clock(),
      direct: DirectLink(
        origin: DirectLink.normalizeOrigin(origin),
        token: token,
      ),
    );
    await _persist(_book.replacing(assistant));
    return assistant;
  }

  /// Adds the one local assistant this device allows, with [config].
  ///
  /// Throws [LocalLimitException] when a local deployment already exists; the
  /// app offers to open it instead.
  Future<DshAssistant> addLocalAssistant({
    required String label,
    required LocalEnvironmentConfig config,
  }) async {
    if (_book.hasLocal) throw const LocalLimitException();
    final assistant = DshAssistant(
      id: _idGenerator(),
      label: _label(label),
      kind: AssistantKind.local,
      createdAt: _clock(),
      local: const LocalLink(),
    );
    await _persist(_book.replacing(assistant).withLocal(config));
    return assistant;
  }

  /// Replaces [assistant] in the book.
  Future<void> updateAssistant(DshAssistant assistant) =>
      _persist(_book.replacing(assistant));

  /// Forgets [id]. Removing the local assistant forgets its environment too.
  Future<void> removeAssistant(String id) => _persist(_book.removing(id));

  /// Remembers which assistant was open; does not touch identities.
  Future<void> selectAssistant(String? id) => _persist(_book.selecting(id));

  /// Records that a Harness was reached, which sorts it to the top.
  Future<void> touchAssistant(String id) async {
    final assistant = _book.byId(id);
    if (assistant == null) return;
    await _persist(_book.replacing(assistant.copyWith(lastOpenedAt: _clock())));
  }

  /// Sets the open-at-launch switch on one assistant and clears it elsewhere.
  Future<void> setAutoOpen(String id, {required bool open}) =>
      _persist(_book.withAutoOpen(id, open: open));

  /// Replaces the local deployment config, or forgets it when null.
  Future<void> setLocalEnvironment(LocalEnvironmentConfig? config) =>
      _persist(_book.withLocal(config));

  /// Replaces the whole book, e.g. after a reset.
  Future<void> replaceAll(AssistantBook book) => _persist(book);

  String _label(String label) =>
      label.trim().isEmpty ? defaultLabel : label.trim();

  Future<void> _persist(AssistantBook book) async {
    await _store.write(jsonEncode(book.toJson()));
    _book = book;
  }

  /// The label an assistant gets when the user does not name it.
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
