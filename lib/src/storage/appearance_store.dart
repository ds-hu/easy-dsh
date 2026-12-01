// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'private_file.dart';

/// Keeps the one app-wide appearance choice.
///
/// The theme mode is a preference, not part of the book of assistants: losing
/// it must never affect a saved connection, so it lives in its own small file
/// and a damaged value simply falls back to following the system.
abstract interface class AppearanceStore {
  /// The stored mode, or null when the user never chose one.
  Future<ThemeMode?> read();

  /// Stores [mode].
  Future<void> write(ThemeMode mode);
}

/// The appearance choice in the app's private support directory.
final class FileAppearanceStore implements AppearanceStore {
  /// Creates a store over [file].
  FileAppearanceStore(this.file);

  /// Opens `appearance.json` inside the app support directory.
  static Future<FileAppearanceStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return FileAppearanceStore(File(p.join(directory.path, 'appearance.json')));
  }

  /// The file the mode is read from and written to.
  final File file;

  /// Serializes writes so the last tap is the one on disk even when the user
  /// flips the theme quickly.
  Future<void> _pendingWrite = Future<void>.value();

  @override
  Future<ThemeMode?> read() async {
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      return decodeThemeModeName(decoded['theme']);
    } on Object {
      // A missing or damaged preference is not worth an error: the system
      // default is a valid answer.
      return null;
    }
  }

  @override
  Future<void> write(ThemeMode mode) {
    final contents = jsonEncode({'theme': themeModeName(mode)});
    final next = _pendingWrite.then((_) async {
      try {
        await writePrivateFile(file, contents);
      } on Object {
        // A preference that cannot be saved only means the system default
        // comes back next launch; it must not surface as an error.
      }
    });
    _pendingWrite = next;
    return next;
  }
}

/// The stored spelling of [mode].
String themeModeName(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'system',
  ThemeMode.light => 'light',
  ThemeMode.dark => 'dark',
};

/// A [ThemeMode] from its stored spelling, or null when unrecognised.
ThemeMode? decodeThemeModeName(Object? value) => switch (value) {
  'system' => ThemeMode.system,
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => null,
};
