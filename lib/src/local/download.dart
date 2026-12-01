// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Reports download progress: bytes received, and total when the server sends
/// a length.
typedef DownloadProgress = void Function(int received, int? total);

/// Thrown when a download does not match its pinned digest.
final class DownloadChecksumException implements Exception {
  /// Creates the exception.
  const DownloadChecksumException(this.path, this.expected, this.actual);

  /// The downloaded file.
  final String path;

  /// The digest the caller asked for.
  final String expected;

  /// The digest on disk.
  final String actual;

  @override
  String toString() =>
      'DownloadChecksumException($path, expected $expected, got $actual)';
}

/// The SHA-256 of [file] as lowercase hex.
Future<String> sha256OfFile(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

/// Whether [file]'s SHA-256 is [expected] (case-insensitive).
Future<bool> verifySha256(File file, String expected) async =>
    await sha256OfFile(file) == expected.trim().toLowerCase();

/// Downloads [url] to [destination], atomically.
///
/// [expectedSha256] is verified before the file replaces any existing one;
/// a mismatch throws [DownloadChecksumException]. A partial file is removed on
/// failure, so a retry starts clean.
Future<void> downloadToFile(
  Uri url,
  File destination, {
  DownloadProgress? onProgress,
  String? expectedSha256,
  HttpClient? client,
}) async {
  final owned = client == null;
  final http = client ?? HttpClient();
  http.connectionTimeout = const Duration(seconds: 30);
  final temporary = File('${destination.path}.part');
  try {
    if (!await destination.parent.exists()) {
      await destination.parent.create(recursive: true);
    }
    final request = await http.getUrl(url);
    request.followRedirects = true;
    request.maxRedirects = 6;
    request.headers.set(HttpHeaders.acceptHeader, '*/*');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode} for $url', uri: url);
    }
    final total = response.contentLength > 0 ? response.contentLength : null;
    var received = 0;
    final sink = temporary.openWrite();
    try {
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    if (expectedSha256 != null) {
      final actual = await sha256OfFile(temporary);
      if (actual != expectedSha256.trim().toLowerCase()) {
        await temporary.delete();
        throw DownloadChecksumException(
          destination.path,
          expectedSha256,
          actual,
        );
      }
    }
    await temporary.rename(destination.path);
  } finally {
    if (await temporary.exists()) {
      try {
        await temporary.delete();
      } on FileSystemException {
        // Best effort; the next download overwrites it.
      }
    }
    if (owned) http.close(force: true);
  }
}

/// Extracts a `.tar.gz` (or plain `.tar`) into [destination].
///
/// Tar metadata is honoured: modes are applied with `chmod`, symlinks are
/// created as symlinks, and hard links are copied because the target may not
/// have been written yet. Entry paths are refused when they escape
/// [destination] — a downloaded archive is still untrusted input.
///
/// The archive is decompressed through a temporary `.tar` file and decoded from
/// disk, so a 60 MB Node.js tarball does not have to be held in memory twice
/// on a phone.
Future<void> extractTarGz(File archive, Directory destination) async {
  final compressed =
      archive.path.endsWith('.gz') || archive.path.endsWith('.tgz');
  if (!compressed) {
    final input = InputFileStream(archive.path);
    try {
      await _extractArchive(
        TarDecoder().decodeStream(input, verify: true),
        destination,
      );
    } finally {
      await input.close();
    }
    return;
  }
  final temporaryTar = File('${archive.path}.tar.tmp');
  try {
    await gzip.decoder.bind(archive.openRead()).pipe(temporaryTar.openWrite());
    final input = InputFileStream(temporaryTar.path);
    try {
      await _extractArchive(
        TarDecoder().decodeStream(input, verify: true),
        destination,
      );
    } finally {
      await input.close();
    }
  } finally {
    if (await temporaryTar.exists()) {
      try {
        await temporaryTar.delete();
      } on FileSystemException {
        // A stray temp file is harmless; the next extraction overwrites it.
      }
    }
  }
}

/// Extracts a zip archive (used for Node.js on Windows) into [destination],
/// with the same path-escape checks as [extractTarGz].
Future<void> extractZip(File archive, Directory destination) async {
  final bytes = await archive.readAsBytes();
  final zip = ZipDecoder().decodeBytes(bytes);
  await _extractArchive(zip, destination);
}

Future<void> _extractArchive(Archive tar, Directory destination) async {
  await destination.create(recursive: true);
  final root = destination.absolute.path;
  final pendingLinks = <({String path, String target, bool hard})>[];
  final pendingModes = <({String path, int mode})>[];
  for (final entry in tar.files) {
    final name = entry.name.replaceAll('\\', '/');
    if (name.isEmpty || name == '.' || name == './') continue;
    final target = p.normalize(p.join(root, name));
    if (!p.isWithin(root, target) && target != root) {
      throw FormatException('archive entry escapes destination: $name');
    }
    if (entry.isSymbolicLink) {
      pendingLinks.add((
        path: target,
        target: entry.symbolicLink!,
        hard: false,
      ));
      continue;
    }
    if (entry.isHardLink) {
      // The decoder rewrites a hard link's target relative to the link's own
      // folder; joining it with the archive root would look for the source in
      // the wrong directory (or silently skip every hard link).
      final source = p.normalize(
        p.join(p.dirname(target), entry.symbolicLink!),
      );
      if (!p.isWithin(root, source)) {
        throw FormatException(
          'archive hard link escapes destination: ${entry.name}',
        );
      }
      pendingLinks.add((path: target, target: source, hard: true));
      continue;
    }
    if (entry.isDirectory) {
      await Directory(target).create(recursive: true);
      pendingModes.add((path: target, mode: entry.mode));
      continue;
    }
    final file = File(target);
    await file.parent.create(recursive: true);
    final data = entry.readBytes();
    if (data != null) {
      await file.writeAsBytes(data, flush: true);
    } else {
      await file.writeAsBytes(const <int>[], flush: true);
    }
    pendingModes.add((path: target, mode: entry.mode));
  }
  // Permissions are applied in batches: a Node.js tarball has thousands of
  // files, and one `chmod` process per file would dominate the install.
  await _applyModes(pendingModes);
  // Links go last: a tar may list a link before its target, and a hard link
  // needs the target file to exist.
  for (final link in pendingLinks) {
    final parent = Directory(p.dirname(link.path));
    await parent.create(recursive: true);
    final existingType = await FileSystemEntity.type(
      link.path,
      followLinks: false,
    );
    if (existingType == FileSystemEntityType.directory) {
      await Directory(link.path).delete(recursive: true);
    } else if (existingType != FileSystemEntityType.notFound) {
      await File(link.path).delete();
    }
    if (link.hard) {
      final source = File(link.target);
      if (!await source.exists()) {
        // A silently missing hard link makes the extracted tree subtly wrong
        // (npm's `.bin` shims are hard links); fail the install instead.
        throw FormatException(
          'archive hard link target is missing: ${link.target}',
        );
      }
      await source.copy(link.path);
    } else {
      await Link(link.path).create(link.target);
    }
  }
}

Future<void> _applyModes(List<({String path, int mode})> entries) async {
  if (entries.isEmpty) return;
  final byMode = <int, List<String>>{};
  for (final entry in entries) {
    final mode = entry.mode & 0x1FF;
    if (mode == 0) continue;
    (byMode[mode] ??= <String>[]).add(entry.path);
  }
  for (final MapEntry(key: mode, value: paths) in byMode.entries) {
    const batchSize = 64;
    for (var start = 0; start < paths.length; start += batchSize) {
      final batch = paths.sublist(
        start,
        start + batchSize > paths.length ? paths.length : start + batchSize,
      );
      try {
        final result = await Process.run('chmod', [
          mode.toRadixString(8),
          ...batch,
        ]);
        if (result.exitCode != 0) {
          // Android and minimal hosts may not expose chmod; files still exist.
          return;
        }
      } on ProcessException {
        // Same: a missing chmod is not a failed extraction.
        return;
      }
    }
  }
}

/// The current UTC time, truncated to milliseconds: a small helper the local
/// stores share for `updatedAt` stamps.
DateTime utcNow() => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().toUtc().millisecondsSinceEpoch,
  isUtc: true,
);

/// A random hex id, for local deployment records and log runs.
String randomId([int bytes = 8]) {
  final random = Random.secure();
  final buffer = Uint8List(bytes);
  for (var index = 0; index < bytes; index++) {
    buffer[index] = random.nextInt(256);
  }
  return buffer.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}
