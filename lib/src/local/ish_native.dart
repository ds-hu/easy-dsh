// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/services.dart';

/// One thing that happened to a guest command.
enum IshRunEventKind {
  /// Bytes the command wrote to stdout.
  stdout,

  /// Bytes the command wrote to stderr.
  stderr,

  /// The command finished; [IshRunEvent.exitCode] is set.
  exit,
}

/// One event from a guest command started with [IshNative.run].
final class IshRunEvent {
  /// Creates an event.
  const IshRunEvent({
    required this.runId,
    required this.kind,
    this.bytes,
    this.exitCode,
    this.timedOut = false,
  });

  /// The run this event belongs to.
  final int runId;

  /// What happened.
  final IshRunEventKind kind;

  /// Raw output bytes for [IshRunEventKind.stdout] and
  /// [IshRunEventKind.stderr]. Chunk boundaries are arbitrary: they are pipe
  /// reads, not lines, and not guaranteed to fall on UTF-8 boundaries.
  final Uint8List? bytes;

  /// The guest exit status for [IshRunEventKind.exit], or -1 when the guest
  /// process could not be reaped.
  final int? exitCode;

  /// Whether the exit was caused by the run's timeout rather than the command.
  final bool timedOut;
}

/// A failure reported by the native iSH bridge.
///
/// [code] is one of the stable strings in ios/Runner/Ish/ISHBridge.m
/// (`ish_boot_failed`, `rootfs_missing`, `command_start_failed`, …); the
/// runtime maps them onto its own [LocalRuntimeException] codes.
final class IshBridgeException implements Exception {
  /// Creates a bridge failure.
  const IshBridgeException(this.code, this.message);

  /// A stable reason code from the native side.
  final String code;

  /// A short technical message, never a secret.
  final String message;

  @override
  String toString() => 'IshBridgeException($code: $message)';
}

/// Wire-level access to the embedded iSH environment.
///
/// This class is only the method-channel client: it owns no policy and no
/// state beyond the event stream. [IshRuntime] decides what to run and what a
/// failure means. The channel name and method names must match
/// ios/Runner/Ish/ISHBridge.m.
final class IshNative {
  /// Creates the client over [channel] (injectable so tests can fake it).
  IshNative({MethodChannel channel = const MethodChannel(channelName)})
    // The channel stays private: tests inject a fake through this one seam.
    // ignore: prefer_initializing_formals
    : _channel = channel;

  /// The channel name shared with the native bridge.
  static const String channelName = 'easy_dsh/ish';

  final MethodChannel _channel;
  final StreamController<IshRunEvent> _events =
      StreamController<IshRunEvent>.broadcast();
  bool _listening = false;

  /// Events from every live run. The caller filters by
  /// [IshRunEvent.runId]; the stream is broadcast so several commands can be
  /// watched at once (the server plus a file operation).
  Stream<IshRunEvent> get events => _events.stream;

  /// Starts delivering [events]. Idempotent. Must be called before [run],
  /// otherwise exit notifications would be dropped.
  void listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  /// Stops delivering events and clears the handler. The native kernel keeps
  /// running; [IshRuntime.dispose] is what cancels commands.
  Future<void> dispose() async {
    if (!_listening) return;
    _listening = false;
    _channel.setMethodCallHandler(null);
    await _events.close();
  }

  /// Whether the native bridge is linked into this build at all.
  Future<bool> isAvailable() async {
    try {
      await probe();
      return true;
    } on MissingPluginException {
      return false;
    } on IshBridgeException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Reads the kernel and device snapshot (`booted`, `arch`, `diskBytes`, …).
  Future<Map<String, Object?>> probe() async {
    final result = await _invoke<Map<Object?, Object?>>('probe');
    return _stringKeyed(result);
  }

  /// Resolves a file bundled into the app ([name] as it appears in the app
  /// bundle root), e.g. `alpine-rootfs.zip`.
  Future<String> bundlePath(String name) async {
    final result = await _invoke<String>('bundlePath', <String, Object?>{
      'name': name,
    });
    if (result == null || result.isEmpty) {
      throw const IshBridgeException('missing_resource', 'bundle path missing');
    }
    return result;
  }

  /// Boots the guest kernel against the fakefs root at [rootfsPath] (a host
  /// directory containing `data/` and `meta.db`). Idempotent for the same path.
  Future<void> boot(String rootfsPath) async {
    await _invoke<void>('boot', <String, Object?>{'rootfsPath': rootfsPath});
  }

  /// Starts `/bin/sh -lc <command>` in [cwd] and returns once the guest task
  /// exists. Output and the exit arrive on [events].
  ///
  /// [timeout] of [Duration.zero] means no timeout; the native side enforces
  /// it and reports `timedOut` on the exit event.
  Future<void> run({
    required int runId,
    required String command,
    required String cwd,
    Map<String, String> environment = const <String, String>{},
    Duration timeout = Duration.zero,
  }) async {
    await _invoke<void>('run', <String, Object?>{
      'runId': runId,
      'command': command,
      'cwd': cwd,
      'environment': environment,
      'timeoutMs': timeout.inMilliseconds,
    });
  }

  /// Sends SIGTERM (then SIGKILL) to [runId] and its descendants. Returns
  /// false when the run already finished.
  Future<bool> cancel(int runId) async {
    final result = await _invoke<bool>('cancel', <String, Object?>{
      'runId': runId,
    });
    return result ?? false;
  }

  /// Lists one guest directory; entries are maps with the keys documented on
  /// [IshRuntime.files].
  Future<List<Map<String, Object?>>> fsList(String path) async {
    final result = await _invoke<List<Object?>>('fsList', <String, Object?>{
      'path': path,
    });
    return <Map<String, Object?>>[
      for (final entry in result ?? const <Object?>[])
        if (entry is Map<Object?, Object?>) _stringKeyed(entry),
    ];
  }

  /// Reads a UTF-8 guest text file, refusing anything larger than [maxBytes].
  Future<String> fsReadText(String path, {int maxBytes = 1024 * 1024}) async {
    final result = await _invoke<String>('fsReadText', <String, Object?>{
      'path': path,
      'maxBytes': maxBytes,
    });
    return result ?? '';
  }

  /// Replaces a UTF-8 guest text file.
  Future<void> fsWriteText(String path, String contents) async {
    await _invoke<void>('fsWriteText', <String, Object?>{
      'path': path,
      'contents': contents,
    });
  }

  /// Creates one guest directory (parents included).
  Future<void> fsMkdir(String path) async {
    await _invoke<void>('fsMkdir', <String, Object?>{'path': path});
  }

  /// Renames or moves a guest path.
  Future<void> fsRename(String from, String to) async {
    await _invoke<void>('fsRename', <String, Object?>{'from': from, 'to': to});
  }

  /// Deletes a guest path, recursively for a directory.
  Future<void> fsDelete(String path) async {
    await _invoke<void>('fsDelete', <String, Object?>{'path': path});
  }

  /// Copies a host file into a guest directory, keeping the basename.
  Future<void> fsImport(String hostPath, String directory) async {
    await _invoke<void>('fsImport', <String, Object?>{
      'hostPath': hostPath,
      'directory': directory,
    });
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw IshBridgeException(error.code, error.message ?? error.code);
    } on MissingPluginException {
      throw const IshBridgeException(
        'sandbox_unavailable',
        'the iSH native bridge is not linked into this build',
      );
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method != 'runEvent') return null;
    final arguments = call.arguments;
    if (arguments is! Map<Object?, Object?>) return null;
    final rawRunId = arguments['runId'];
    final runId = rawRunId is int
        ? rawRunId
        : rawRunId is num
        ? rawRunId.toInt()
        : null;
    if (runId == null) return null;
    final type = arguments['type'];
    if (type == 'exit') {
      final rawCode = arguments['code'];
      final code = rawCode is int
          ? rawCode
          : rawCode is num
          ? rawCode.toInt()
          : -1;
      _emit(
        IshRunEvent(
          runId: runId,
          kind: IshRunEventKind.exit,
          exitCode: code,
          timedOut: arguments['timedOut'] == true,
        ),
      );
      return null;
    }
    if (type != 'stdout' && type != 'stderr') return null;
    final rawBytes = arguments['bytes'];
    final Uint8List? bytes = switch (rawBytes) {
      final Uint8List value => value,
      final List<int> value => Uint8List.fromList(value),
      final List<Object?> value => Uint8List.fromList(<int>[
        for (final byte in value)
          if (byte is int) byte,
      ]),
      _ => null,
    };
    if (bytes == null) return null;
    _emit(
      IshRunEvent(
        runId: runId,
        kind: type == 'stderr'
            ? IshRunEventKind.stderr
            : IshRunEventKind.stdout,
        bytes: bytes,
      ),
    );
    return null;
  }

  void _emit(IshRunEvent event) {
    if (_events.isClosed) return;
    _events.add(event);
  }

  static Map<String, Object?> _stringKeyed(Map<Object?, Object?>? raw) {
    if (raw == null) return <String, Object?>{};
    return <String, Object?>{
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
}
