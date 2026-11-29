// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The path of a locally built `libtailcat-testrelay`, from the
/// `EASY_DSH_TEST_RELAY` environment variable. Null means no local relay was
/// provided, so the end-to-end tests cannot run hermetically.
String? get testRelayPath {
  final value = Platform.environment['EASY_DSH_TEST_RELAY'];
  return value == null || value.trim().isEmpty ? null : value.trim();
}

/// A DERP relay and STUN server on 127.0.0.1, so an end-to-end run never
/// touches the public relays. Built by `tool/testrelay/build.dart`.
final class LocalRelay {
  LocalRelay._(this._process, this.region);

  /// Starts the relay and waits for it to print its `DERPRegion`.
  static Future<LocalRelay> start(String binary) async {
    final process = await Process.start(binary, const []);
    try {
      final line = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 30));
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, Object?> || decoded['region'] is! Map) {
        throw StateError('the relay did not print a region: $line');
      }
      return LocalRelay._(process, decoded['region']! as Map<String, Object?>);
    } on Object {
      process.kill();
      rethrow;
    }
  }

  final Process _process;

  /// The `DERPRegion` to hand to `TailcatServerConfig.region`.
  final Map<String, Object?> region;

  /// Whether the relay is still running.
  bool get isRunning => !_exited;
  bool _exited = false;

  /// Closes the relay's stdin, which makes it exit.
  Future<void> stop() async {
    if (_exited) return;
    _exited = true;
    try {
      await _process.stdin.close();
    } on Object {
      // Already gone.
    }
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill();
        return -1;
      },
    );
  }
}
