// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage/private_file.dart';

/// The loopback port a live `dsh web` was last seen on.
///
/// Android's optional background running keeps the app process — and the PRoot
/// child that runs `dsh web` — alive after the Flutter engine is destroyed. The
/// next launch has no server handle in memory, so it remembers the port
/// instead: once the tokenless origin answers like a Harness, the new
/// controller adopts that server rather than starting a second one on a new
/// port and orphaning the first.
final class LocalServerRecord {
  /// Creates a record for a server bound to [port].
  const LocalServerRecord({required this.port, this.pid});

  /// The loopback port `dsh web` bound.
  final int port;

  /// The host process id, when the runtime could report one.
  final int? pid;

  /// The tokenless origin the server answers on.
  Uri get uri => Uri.parse('http://127.0.0.1:$port');

  /// Encodes the record for the store.
  Map<String, Object?> toJson() => <String, Object?>{
    'port': port,
    if (pid != null) 'pid': pid,
  };

  /// Decodes a stored record, or null when [raw] is not a valid one.
  ///
  /// Defensive on purpose: the document is read during launch, so a missing,
  /// damaged or hand-edited file must read as "no server to adopt" — exactly
  /// like a stale record — and never interrupt the start that follows.
  static LocalServerRecord? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final rawPort = raw['port'];
    // Port 0 is the "automatic" request, never a bound port; the upper bound
    // keeps an edited file from producing an unusable origin.
    if (rawPort is! int || rawPort < 1 || rawPort > 65535) return null;
    final rawPid = raw['pid'];
    final pid = rawPid is int && rawPid > 0 ? rawPid : null;
    return LocalServerRecord(port: rawPort, pid: pid);
  }
}

/// Remembers the running server's port across an engine restart.
///
/// This is not part of the book: it describes one process, not an assistant.
/// Implementations treat persistence as best effort — a failed read is "no
/// record", a failed write is ignored — because the reconciled state is only an
/// optimisation over starting a fresh server.
abstract interface class LocalServerRecordStore {
  /// The saved record, or null when there is none (or it cannot be read).
  Future<LocalServerRecord?> read();

  /// Saves [record], or clears the saved one when [record] is null.
  Future<void> write(LocalServerRecord? record);
}

/// The record in the app's private support directory (`local_server.json`).
///
/// Follows the background-running preference: one small JSON document written
/// atomically through [writePrivateFile]. Read and write failures are
/// swallowed; a lost record only costs one extra server start after the app
/// process dies, which the user never notices beyond that start.
final class FileLocalServerRecordStore implements LocalServerRecordStore {
  /// Creates a store over [file].
  FileLocalServerRecordStore(this.file);

  /// Opens `local_server.json` inside the app support directory.
  static Future<LocalServerRecordStore> open() async {
    final directory = await getApplicationSupportDirectory();
    return FileLocalServerRecordStore(
      File(p.join(directory.path, 'local_server.json')),
    );
  }

  /// The file the record is read from and written to.
  final File file;

  @override
  Future<LocalServerRecord?> read() async {
    try {
      return LocalServerRecord.fromJson(jsonDecode(await file.readAsString()));
    } on Object {
      // A missing or damaged record means no server is known to be running;
      // starting one is always safe, so this is the null answer.
      return null;
    }
  }

  @override
  Future<void> write(LocalServerRecord? record) async {
    try {
      if (record == null) {
        if (await file.exists()) await file.delete();
        return;
      }
      await writePrivateFile(file, jsonEncode(record.toJson()));
    } on Object {
      // Losing the record only means the next engine starts a server instead
      // of adopting this one; adoption must never surface a store error.
    }
  }
}
