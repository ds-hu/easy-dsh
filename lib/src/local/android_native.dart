// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/services.dart';

/// What the Android side knows about this APK that Dart cannot read itself.
final class AndroidNativeInfo {
  /// Creates the snapshot. Both values are null on a non-Android platform.
  const AndroidNativeInfo({this.nativeLibraryDir, this.abi});

  /// `applicationInfo.nativeLibraryDir`: where Android extracted the APK's
  /// `.so` files, including the pinned PRoot runtime.
  final String? nativeLibraryDir;

  /// The primary ABI of the running APK, e.g. `arm64-v8a`.
  final String? abi;

  /// Whether both values were answered.
  bool get isComplete =>
      (nativeLibraryDir ?? '').isNotEmpty && (abi ?? '').isNotEmpty;
}

/// Reads [AndroidNativeInfo] from the app's `MainActivity`.
///
/// This is the only platform channel the local deployment uses: everything else
/// (`Process.start` on the PRoot binary, downloads, extraction) is plain
/// `dart:io`. An interface so unit tests can fake it, since the channel cannot
/// answer off-device.
abstract interface class AndroidNative {
  /// Resolves the directory and ABI, or an empty snapshot elsewhere.
  Future<AndroidNativeInfo> resolve();
}

/// The production [AndroidNative], backed by `MethodChannel('easy_dsh/native')`
/// (see `android/.../MainActivity.kt`). Returns an empty snapshot on every
/// other platform and when the channel is not registered, so desktop tests and
/// builds never fail on it.
final class ChannelAndroidNative implements AndroidNative {
  /// Creates the wrapper.
  const ChannelAndroidNative({this.channel = const MethodChannel(channelName)});

  /// The channel [MainActivity] answers on.
  static const String channelName = 'easy_dsh/native';

  /// The channel to ask; injectable for tests.
  final MethodChannel channel;

  @override
  Future<AndroidNativeInfo> resolve() async {
    if (!Platform.isAndroid) return const AndroidNativeInfo();
    try {
      final nativeLibraryDir = await channel.invokeMethod<String>(
        'nativeLibraryDir',
      );
      final abi = await channel.invokeMethod<String>('abi');
      return AndroidNativeInfo(nativeLibraryDir: nativeLibraryDir, abi: abi);
    } on PlatformException {
      return const AndroidNativeInfo();
    } on MissingPluginException {
      return const AndroidNativeInfo();
    }
  }
}
