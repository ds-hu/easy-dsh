// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage/private_file.dart';

/// Remembers whether the user allowed background running.
///
/// This is a preference, not part of the book: it does not describe an
/// assistant and losing it only means the app asks once more after a restart,
/// so it lives in its own small file. The safe answer for a missing or damaged
/// file is false — nothing starts without the user asking.
abstract interface class BackgroundRunStore {
  /// Whether the user allowed background running.
  Future<bool> readEnabled();

  /// Stores the user's choice.
  Future<void> writeEnabled(bool enabled);
}

/// The choice in the app's private support directory (`background_run.json`).
///
/// Follows the appearance and update-skip stores: one small JSON document
/// written atomically through [writePrivateFile]. Read and write failures are
/// swallowed because the preference is not worth an error dialog in the user's
/// face; the controller still keeps the choice for the current session.
final class FileBackgroundRunStore implements BackgroundRunStore {
  /// Creates a store over [file].
  FileBackgroundRunStore(this.file);

  /// Opens `background_run.json` inside the app support directory.
  static Future<BackgroundRunStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return FileBackgroundRunStore(
      File(p.join(directory.path, 'background_run.json')),
    );
  }

  /// The file the choice is read from and written to.
  final File file;

  @override
  Future<bool> readEnabled() async {
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return false;
      return decoded['enabled'] == true;
    } on Object {
      // A missing or damaged preference means "not allowed", which is the
      // state that starts nothing.
      return false;
    }
  }

  @override
  Future<void> writeEnabled(bool enabled) async {
    try {
      await writePrivateFile(
        file,
        jsonEncode(<String, Object?>{'enabled': enabled}),
      );
    } on Object {
      // Losing the preference only means the user is asked once more after a
      // restart; the switch must not fail in the user's face.
    }
  }
}
