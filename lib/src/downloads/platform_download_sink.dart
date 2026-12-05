// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'download_sink.dart';

/// The production sink for the platform this build runs on.
///
/// Android writes into the shared Downloads folder, where the system file
/// manager and the Downloads app list it. iOS writes into the app's Documents
/// folder, which its Info.plist exposes to the Files app. Desktop platforms
/// write into the user's Downloads folder. Linux never reaches this code: it
/// has no embedded WebView, so the Harness page (and its downloads) belong to
/// the system browser.
DownloadSink platformDownloadSink() {
  if (Platform.isAndroid) return const AndroidDownloadSink();
  return FileDownloadSink(
    place: Platform.isIOS
        ? DownloadPlace.appDocuments
        : DownloadPlace.downloads,
  );
}

/// The Android sink, backed by the `easy_dsh/download` method channel.
///
/// The native side (`android/.../DownloadChannel.kt`) copies the finished
/// temporary file into the shared Downloads folder through MediaStore on
/// Android 10+, so no storage permission is involved. Below Android 10 it
/// writes into the app's own external files directory and says so; the
/// channel's answer carries which of the two happened.
final class AndroidDownloadSink implements DownloadSink {
  /// Creates the sink.
  const AndroidDownloadSink();

  /// The channel the native side answers on.
  static const MethodChannel channel = MethodChannel('easy_dsh/download');

  @override
  Future<SavedDownload> save({
    required String name,
    required String mimeType,
    required File source,
  }) async {
    try {
      final answer = await channel.invokeMapMethod<String, Object?>('save', {
        'path': source.path,
        'name': name,
        'mimeType': mimeType,
      });
      if (answer == null) {
        throw const DownloadSaveException('the platform gave no answer');
      }
      final place = switch (answer['place']) {
        'downloads' => DownloadPlace.downloads,
        'appStorage' => DownloadPlace.appStorage,
        _ => DownloadPlace.appStorage,
      };
      final saved = answer['name'];
      return SavedDownload(
        name: saved is String && saved.isNotEmpty ? saved : name,
        place: place,
      );
    } on PlatformException catch (error) {
      throw DownloadSaveException(error.message ?? error.code);
    } on MissingPluginException {
      throw const DownloadSaveException(
        'this build has no Android download channel',
      );
    }
  }
}

/// The iOS and desktop sink: a Dart file copy into one directory.
///
/// iOS uses the app's Documents folder (`appDocuments`); macOS and Windows use
/// the user's Downloads folder (`downloads`). A name that is already taken
/// gets a ` (1)` suffix, the way the platform's own save panels behave, and
/// the returned [SavedDownload.name] carries the final name.
final class FileDownloadSink implements DownloadSink {
  /// Creates the sink for [place].
  ///
  /// [directory] overrides the resolved folder for tests and for the WebView
  /// e2e, which must not write into the runner's real Downloads folder.
  const FileDownloadSink({required this.place, this.directory});

  /// Where the files are presented to the user.
  final DownloadPlace place;

  /// The folder to write into, instead of the platform's.
  final Directory? directory;

  @override
  Future<SavedDownload> save({
    required String name,
    required String mimeType,
    required File source,
  }) async {
    final target = directory ?? await _platformDirectory();
    try {
      await target.create(recursive: true);
      final file = await _unique(target, safeDownloadName(name));
      await source.copy(file.path);
      return SavedDownload(name: p.basename(file.path), place: place);
    } on FileSystemException catch (error) {
      throw DownloadSaveException(error.message);
    }
  }

  Future<Directory> _platformDirectory() async {
    final Directory? base = place == DownloadPlace.appDocuments
        ? await getApplicationDocumentsDirectory()
        : await getDownloadsDirectory();
    if (base == null) {
      throw const DownloadSaveException(
        'this platform has no Downloads folder',
      );
    }
    return base;
  }

  Future<File> _unique(Directory directory, String name) async {
    var candidate = File(p.join(directory.path, name));
    if (!await candidate.exists()) return candidate;
    final extension = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    for (var index = 1; index < 1000; index++) {
      candidate = File(p.join(directory.path, '$base ($index)$extension'));
      if (!await candidate.exists()) return candidate;
    }
    throw const DownloadSaveException('too many files with the same name');
  }
}
