// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'download_sink.dart';

/// The one message a finished transfer is reported with, for the screen's
/// toast.
sealed class DownloadOutcome {
  const DownloadOutcome();
}

/// The file is on disk.
final class DownloadSaved extends DownloadOutcome {
  /// Creates the success outcome.
  const DownloadSaved(this.saved);

  /// Where it went and its final name.
  final SavedDownload saved;
}

/// The transfer or the save failed.
final class DownloadFailed extends DownloadOutcome {
  /// Creates the failure outcome for the sanitized file name.
  const DownloadFailed(this.name);

  /// The file name the page proposed, before the platform would have renamed
  /// it.
  final String name;
}

/// Receives one downloaded file from the Harness page, chunk by chunk, and
/// hands the finished temporary file to a [DownloadSink].
///
/// The page's JavaScript bridge cannot give the app a Blob directly, so the
/// injected script reads the blob or same-origin URL and posts base64 chunks
/// through the WebView's JavaScript handler. This class writes them to a
/// temporary file and only calls the sink when the last chunk arrived, so the
/// user never sees a half file in Downloads.
///
/// One controller serves the whole app: a page kept alive across visits to the
/// Harness screen keeps sending to the same handler, and a transfer that
/// started before the user left still finishes.
final class HarnessDownloadController {
  /// Creates the controller over [sink].
  ///
  /// [temporaryDirectory] is injectable so tests can write under their own
  /// temp root instead of the platform's cache.
  factory HarnessDownloadController({
    required DownloadSink sink,
    Future<Directory> Function()? temporaryDirectory,
  }) => HarnessDownloadController._(
    sink,
    temporaryDirectory ?? getTemporaryDirectory,
  );

  HarnessDownloadController._(this._sink, this._temporaryDirectory);

  final DownloadSink _sink;
  final Future<Directory> Function() _temporaryDirectory;
  final StreamController<DownloadOutcome> _outcomes =
      StreamController<DownloadOutcome>.broadcast();
  final Map<String, _Transfer> _transfers = {};

  Directory? _staging;
  int _sequence = 0;
  bool _disposed = false;

  /// Finished transfers, for the Harness screen to report.
  ///
  /// Broadcast, because the screen may be recreated while the page (and a
  /// transfer) is kept alive; a finished download with no listener is still on
  /// disk.
  Stream<DownloadOutcome> get outcomes => _outcomes.stream;

  /// Handles one message from the page's download handler.
  ///
  /// The page sends `begin`, `meta`, `chunk`, `end` and `fail` messages, all
  /// with a per-transfer id. Every answer carries `ok`, so the script can stop
  /// on its first rejected step; a transfer that cannot start or write reports
  /// its own failure and is cleaned up here.
  Future<Map<String, Object?>> handle(List<dynamic> arguments) async {
    if (_disposed || arguments.isEmpty) return _rejected;
    final raw = arguments.first;
    if (raw is! String) return _rejected;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return _rejected;
    }
    if (decoded is! Map<String, dynamic>) return _rejected;
    final id = decoded['id'];
    if (id is! String || id.isEmpty || id.length > 64) return _rejected;
    switch (decoded['t']) {
      case 'begin':
        return _begin(id, decoded);
      case 'meta':
        return _meta(id, decoded);
      case 'chunk':
        return _chunk(id, decoded);
      case 'end':
        return _end(id);
      case 'fail':
        return _fail(id);
      default:
        return _rejected;
    }
  }

  /// Drops any half-written transfer and the staging directory.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final id in _transfers.keys.toList()) {
      await _discard(id);
    }
    await _outcomes.close();
    final staging = _staging;
    _staging = null;
    if (staging != null && await staging.exists()) {
      await staging.delete(recursive: true);
    }
  }

  Future<Map<String, Object?>> _begin(
    String id,
    Map<String, dynamic> message,
  ) async {
    // A new transfer reusing an id means the page lost the old one; the old
    // half file is never going to finish.
    await _discard(id);
    final name = safeDownloadName(
      message['name'] is String ? message['name'] as String : '',
    );
    try {
      final directory = await _stagingDirectory();
      final file = File(p.join(directory.path, 'download-${_sequence++}.part'));
      _transfers[id] = _Transfer(
        name: name,
        file: file,
        sink: file.openWrite(),
      );
      return _accepted;
    } on Object {
      _report(DownloadFailed(name));
      return _rejected;
    }
  }

  Future<Map<String, Object?>> _meta(
    String id,
    Map<String, dynamic> message,
  ) async {
    final transfer = _transfers[id];
    if (transfer == null) return _rejected;
    transfer.mimeType = safeMimeType(message['type']);
    return _accepted;
  }

  Future<Map<String, Object?>> _chunk(
    String id,
    Map<String, dynamic> message,
  ) async {
    final transfer = _transfers[id];
    if (transfer == null) return _rejected;
    final data = message['data'];
    if (data is! String) return _failTransfer(id);
    try {
      transfer.sink.add(base64Decode(data));
    } on FormatException {
      return _failTransfer(id);
    }
    return _accepted;
  }

  Future<Map<String, Object?>> _end(String id) async {
    final transfer = _transfers.remove(id);
    if (transfer == null) return _rejected;
    try {
      await transfer.sink.close();
      final saved = await _sink.save(
        name: transfer.name,
        mimeType: transfer.mimeType,
        source: transfer.file,
      );
      _report(DownloadSaved(saved));
      return _accepted;
    } on Object {
      _report(DownloadFailed(transfer.name));
      return _rejected;
    } finally {
      await _delete(transfer.file);
    }
  }

  Future<Map<String, Object?>> _fail(String id) async {
    final transfer = _transfers[id];
    if (transfer == null) return _rejected;
    await _discard(id);
    _report(DownloadFailed(transfer.name));
    return _accepted;
  }

  /// Stops a transfer that could not be written, reporting it once.
  Future<Map<String, Object?>> _failTransfer(String id) async {
    final transfer = _transfers[id];
    if (transfer == null) return _rejected;
    await _discard(id);
    _report(DownloadFailed(transfer.name));
    return _rejected;
  }

  /// Closes and deletes one in-flight transfer without reporting it.
  Future<void> _discard(String id) async {
    final transfer = _transfers.remove(id);
    if (transfer == null) return;
    try {
      await transfer.sink.close();
    } on Object {
      // The file is deleted anyway; a sink that was already closed has
      // nothing left to fail.
    }
    await _delete(transfer.file);
  }

  void _report(DownloadOutcome outcome) {
    if (_disposed || _outcomes.isClosed) return;
    _outcomes.add(outcome);
  }

  Future<Directory> _stagingDirectory() async {
    final existing = _staging;
    if (existing != null) return existing;
    final base = await _temporaryDirectory();
    final directory = Directory(p.join(base.path, 'harness-downloads'));
    await directory.create(recursive: true);
    _staging = directory;
    return directory;
  }

  Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A leftover temp file is harmless; the next launch's cache cleanup
      // removes it.
    }
  }

  static const Map<String, Object?> _accepted = {'ok': true};
  static const Map<String, Object?> _rejected = {'ok': false};
}

/// One in-flight transfer: the temporary file and what the page said it is.
final class _Transfer {
  _Transfer({required this.name, required this.file, required this.sink});

  final String name;
  final File file;
  final IOSink sink;
  String mimeType = 'application/octet-stream';
}
