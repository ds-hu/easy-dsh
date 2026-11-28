// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Keeps the book in the app's private support directory as one JSON file.
///
/// The file holds tailcat addresses, client private keys and direct launch
/// tokens, so it is written atomically and, on the desktop platforms,
/// restricted to the owner.
final class FileBookStore implements BookStore {
  /// Creates a store over [file], with an optional older [legacyFile] that is
  /// read once when [file] does not exist yet.
  FileBookStore(this.file, {this.legacyFile});

  /// The book inside the app's private support directory.
  ///
  /// Version 1 stored the same data in `servers.json`; that file is read when
  /// `assistants.json` is absent and is left untouched afterwards.
  static Future<FileBookStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return FileBookStore(
      File(p.join(directory.path, 'assistants.json')),
      legacyFile: File(p.join(directory.path, 'servers.json')),
    );
  }

  /// The file the book is read from and written to.
  final File file;

  /// The version 1 file, read only when [file] does not exist yet.
  final File? legacyFile;

  @override
  Future<String?> read() async {
    final primary = await _readOrNull(file);
    if (primary != null) return primary;
    final legacy = legacyFile;
    return legacy == null ? null : _readOrNull(legacy);
  }

  static Future<String?> _readOrNull(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      if (await file.exists()) rethrow;
      return null;
    }
  }

  @override
  Future<void> write(String contents) async {
    final directory = file.parent;
    if (!await directory.exists()) await directory.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(contents, flush: true);
    if (!Platform.isWindows) {
      // Best effort: mobile sandboxes are private already, and a desktop
      // keychain-backed store is out of scope for a first release.
      try {
        await Process.run('chmod', ['600', temporary.path]);
      } on Object {
        // The file is still protected by the user's home directory.
      }
    }
    try {
      await temporary.rename(file.path);
    } on FileSystemException {
      // Windows refuses to replace an existing file with rename.
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    }
  }
}
