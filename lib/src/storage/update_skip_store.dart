// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'private_file.dart';

/// Remembers the release the user asked not to be prompted about.
///
/// This is a preference, not part of the book: losing it only means the app
/// offers that update once more, so it lives in its own small file and a
/// damaged value simply falls back to offering every release.
abstract interface class UpdateSkipStore {
  /// The release tag the user skipped, or null when none was skipped.
  Future<String?> read();

  /// Stores [version] as skipped; null clears the choice.
  Future<void> write(String? version);
}

/// The skipped release in the app's private support directory.
final class FileUpdateSkipStore implements UpdateSkipStore {
  /// Creates a store over [file].
  FileUpdateSkipStore(this.file);

  /// Opens `update.json` inside the app support directory.
  static Future<FileUpdateSkipStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return FileUpdateSkipStore(File(p.join(directory.path, 'update.json')));
  }

  /// The file the choice is read from and written to.
  final File file;

  @override
  Future<String?> read() async {
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      final skipped = decoded['skippedVersion'];
      return skipped is String && skipped.isNotEmpty ? skipped : null;
    } on Object {
      // A missing or damaged preference is not worth an error: offering the
      // update again is a valid answer.
      return null;
    }
  }

  @override
  Future<void> write(String? version) async {
    try {
      await writePrivateFile(
        file,
        jsonEncode(<String, Object?>{'skippedVersion': version}),
      );
    } on Object {
      // Losing the preference only means one more offer; the dialog's Skip
      // action must never fail in the user's face.
    }
  }
}
