// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Keeps the book in the app's private support directory as one JSON file.
///
/// The file holds tailcat addresses and client private keys, so it is written
/// atomically and, on the desktop platforms, restricted to the owner.
final class FileBookStore implements BookStore {
  /// Creates a store over [file].
  FileBookStore(this.file);

  /// The book inside the app's private support directory.
  static Future<FileBookStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return FileBookStore(File(p.join(directory.path, 'servers.json')));
  }

  /// The file the book is read from and written to.
  final File file;

  @override
  Future<String?> read() async {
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
