// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Where a file the Harness page downloaded was saved, in the terms the UI can
/// explain.
enum DownloadPlace {
  /// The platform's Downloads folder: the one the system file manager and the
  /// Downloads app show.
  downloads,

  /// The app's Documents folder, which iOS exposes to the Files app as the
  /// app's own folder. No other platform uses this place.
  appDocuments,

  /// The app's private storage. Android uses it below 10, where writing into
  /// the shared Downloads folder needs a storage permission this app does not
  /// ask for. The system file manager does not list it, and uninstalling the
  /// app deletes it.
  appStorage,
}

/// A finished download, after the platform renamed it if the name was taken.
final class SavedDownload {
  /// Creates the result.
  const SavedDownload({required this.name, required this.place});

  /// The file's final name, which may carry a platform suffix such as
  /// ` (1)`.
  final String name;

  /// Where the file was saved.
  final DownloadPlace place;

  @override
  String toString() => 'SavedDownload($name, $place)';
}

/// Thrown by a [DownloadSink] that could not write the file.
final class DownloadSaveException implements Exception {
  /// Creates the exception with a reason for the log.
  const DownloadSaveException(this.message);

  /// Why the save failed, in English, for diagnostics.
  final String message;

  @override
  String toString() => 'DownloadSaveException($message)';
}

/// Writes one completed transfer where the user can find it.
///
/// The production implementations are [AndroidDownloadSink], which puts the
/// file in Android's shared Downloads folder through MediaStore, and
/// [FileDownloadSink], which writes into the platform's own Downloads or
/// Documents folder. Tests use a fake.
abstract interface class DownloadSink {
  /// Saves [source] under [name] with [mimeType] and says where it went.
  ///
  /// [name] is one file name, never a path (see [safeDownloadName]); the sink
  /// does not interpret directories. The caller deletes [source] after this
  /// returns.
  Future<SavedDownload> save({
    required String name,
    required String mimeType,
    required File source,
  });
}

/// The longest file-name component this app produces, in UTF-8 bytes.
///
/// Most file systems cap a component at 255 bytes; the margin leaves room for
/// a suffix a platform adds (` (1)`) and for a longer extension.
const int _maxNameBytes = 200;

/// Turns an untrusted download name into one safe file name.
///
/// A name comes from a page's `download` attribute or a URL, so it may carry a
/// path (`../../x`), separators, control characters the platform refuses, a
/// trailing dot Windows strips, or one of Windows' reserved device names. The
/// last path component survives and the rest is repaired; an empty result
/// becomes `download`.
String safeDownloadName(String raw) {
  var name = raw.trim();
  // Only the last component may survive: everything before it is a path.
  name = name.split(RegExp(r'[/\\]')).last.trim();
  name = name.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
  name = name.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (name.isEmpty) return 'download';
  if (utf8.encode(name).length > _maxNameBytes) {
    final extension = p.extension(name);
    final room = _maxNameBytes - utf8.encode(extension).length;
    if (room <= 0) return 'download';
    final base = _fit(p.basenameWithoutExtension(name), room);
    if (base.isEmpty) return 'download';
    name = '$base$extension';
  }
  // Windows refuses these names even with a directory and an extension.
  final reserved = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
    caseSensitive: false,
  );
  if (reserved.hasMatch(name)) name = '_$name';
  return name;
}

/// A MIME type to hand to a platform, from a page's untrusted content type.
///
/// An unknown or malformed type becomes `application/octet-stream`, never a
/// string the platform has to interpret.
String safeMimeType(Object? raw) {
  if (raw is! String) return 'application/octet-stream';
  final type = raw.split(';').first.trim().toLowerCase();
  final wellFormed = RegExp(r'^[a-z0-9!#$&^_.+-]+/[a-z0-9!#$&^_.+-]+$')
      .hasMatch(type);
  return wellFormed ? type : 'application/octet-stream';
}

/// The first [bytes] UTF-8 bytes of [text], never splitting a character.
String _fit(String text, int bytes) {
  final buffer = StringBuffer();
  var used = 0;
  for (final rune in text.runes) {
    final character = String.fromCharCode(rune);
    final length = utf8.encode(character).length;
    if (used + length > bytes) break;
    buffer.write(character);
    used += length;
  }
  return buffer.toString();
}
