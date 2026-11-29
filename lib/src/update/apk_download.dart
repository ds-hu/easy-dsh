// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'github_release.dart';
import 'update_selection.dart';

/// Resolves the directory downloaded updates are cached in.
typedef UpdateCacheDirectory = Future<Directory> Function();

/// Downloads and verifies the APK to install, returning it on disk.
///
/// The seam the update controller prepares an APK through, so the controller
/// itself never touches a file system.
typedef ApkPreparer = Future<File> Function(
  UpdateCandidate candidate, {
  required void Function(int received, int? total) onProgress,
});

/// The app's temporary directory plus `updates/`.
///
/// The cache is the right home for a one-shot installer hand-off: Android may
/// clear it under storage pressure, and the `FileProvider` declaration in
/// `AndroidManifest.xml` exposes exactly this subdirectory.
Future<Directory> defaultUpdateCacheDirectory() async {
  final temporary = await getTemporaryDirectory();
  return Directory(p.join(temporary.path, 'updates'));
}

/// Downloads [asset] to [destination], atomically.
///
/// The body is written to a sibling `.part` file first and renamed into place
/// only after a complete, non-empty response arrived, so an interrupted
/// download never looks like an installable APK. [onProgress] gets the bytes
/// received and the total the server announced (or the release's size).
Future<void> downloadApk(
  ReleaseAsset asset,
  File destination, {
  void Function(int received, int? total)? onProgress,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  final temporary = File('${destination.path}.part');
  try {
    await destination.parent.create(recursive: true);
    final request = await client
        .getUrl(asset.downloadUrl)
        .timeout(const Duration(seconds: 30));
    request.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
    request.headers.set(HttpHeaders.userAgentHeader, 'easy-dsh');
    request.followRedirects = true;
    request.maxRedirects = 6;
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException(
        'HTTP ${response.statusCode}',
        uri: asset.downloadUrl,
      );
    }
    final announced = response.contentLength > 0
        ? response.contentLength
        : null;
    final expected = announced ?? (asset.size > 0 ? asset.size : null);
    var received = 0;
    final sink = temporary.openWrite();
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, expected);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    if (received == 0 || await temporary.length() == 0) {
      throw HttpException('the download was empty', uri: asset.downloadUrl);
    }
    await temporary.rename(destination.path);
  } finally {
    // Best effort: a partial file the app cannot delete now is only ever
    // overwritten by the next download, never mistaken for a complete APK.
    await _tryDelete(temporary);
    client.close(force: true);
  }
}

/// Returns the APK for [candidate] in the update cache, downloading it first
/// when it is not there yet.
///
/// A complete file from an earlier attempt is reused (the file name pins the
/// release version and architecture), and a body shorter than the release
/// announced is deleted so a retry starts clean.
Future<File> prepareUpdateApk(
  UpdateCandidate candidate, {
  required void Function(int received, int? total) onProgress,
  UpdateCacheDirectory? cacheDirectory,
}) async {
  final directory = await (cacheDirectory ?? defaultUpdateCacheDirectory)();
  await directory.create(recursive: true);
  final destination = File(p.join(directory.path, candidate.fileName));
  final asset = candidate.asset;
  if (await _isComplete(destination, asset)) {
    final length = await destination.length();
    onProgress(length, length);
    return destination;
  }
  await downloadApk(asset, destination, onProgress: onProgress);
  final length = await destination.length();
  if (length == 0 || (asset.size > 0 && length != asset.size)) {
    await _tryDelete(destination);
    throw StateError('the downloaded ${candidate.fileName} is incomplete');
  }
  onProgress(length, length);
  return destination;
}

/// Deletes [file] when it exists; returns whether it is gone afterwards.
///
/// Cleanup failures are not update failures: the next attempt overwrites the
/// file anyway, so the caller only reports the original problem.
Future<bool> _tryDelete(File file) async {
  if (!await file.exists()) return true;
  try {
    await file.delete();
    return true;
  } on FileSystemException {
    return false;
  }
}

Future<bool> _isComplete(File file, ReleaseAsset asset) async {
  if (!await file.exists()) return false;
  final length = await file.length();
  if (length == 0) return false;
  return asset.size == 0 || length == asset.size;
}
