// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart';

/// Why handing an APK to the system package installer failed.
enum UpdateInstallFailure {
  /// This build or platform has no package installer hand-off.
  unsupported,

  /// The system does not let this app install packages yet.
  permissionDenied,

  /// The APK is signed with a different key than the installed app.
  signatureMismatch,

  /// The downloaded APK is missing or unreadable.
  fileMissing,

  /// No app on the device accepted the install intent.
  noInstaller,

  /// The installer could not be opened for another reason.
  failed,
}

/// What the platform answered when asked to install an APK.
final class UpdateInstallResult {
  /// The platform accepted the APK and opened its installer.
  const UpdateInstallResult.launched() : failure = null, detail = null;

  /// The platform did not open the installer.
  const UpdateInstallResult.failed(this.failure, {this.detail});

  /// Null when the installer was opened; otherwise why it was not.
  final UpdateInstallFailure? failure;

  /// A short technical reason from the platform, when it gave one.
  final String? detail;

  /// Whether the installer was opened.
  bool get launched => failure == null;
}

/// The platform calls the update flow needs: which ABIs this APK runs as, and
/// the hand-off of a downloaded APK to the system package installer.
///
/// An interface so the controller can be tested without a device; see
/// [ChannelUpdatePlatform] for the production implementation.
abstract interface class UpdatePlatform {
  /// Android's `Build.SUPPORTED_ABIS`, most preferred first; empty on a
  /// platform without the channel.
  Future<List<String>> supportedAbis();

  /// Hands the APK at [path] to the system package installer.
  Future<UpdateInstallResult> installApk(String path);

  /// Opens the system page where the user allows this app to install packages.
  ///
  /// Android 8+ gates `REQUEST_INSTALL_PACKAGES` behind a per-app toggle, so
  /// the permission failure has an actionable button instead of only a
  /// sentence. Returns whether the settings page was opened.
  Future<bool> openInstallSettings();
}

/// The production [UpdatePlatform], backed by `MethodChannel('easy_dsh/update')`
/// (see `android/.../UpdateChannel.kt`).
///
/// Every platform failure is returned as an [UpdateInstallResult] instead of
/// being thrown, so a missing installer is a sentence in the page, not a crash.
final class ChannelUpdatePlatform implements UpdatePlatform {
  /// Creates the wrapper.
  const ChannelUpdatePlatform({
    this.channel = const MethodChannel(channelName),
  });

  /// The channel [UpdateChannel] answers on.
  static const String channelName = 'easy_dsh/update';

  /// The channel to talk on; injectable for tests.
  final MethodChannel channel;

  @override
  Future<List<String>> supportedAbis() async {
    try {
      final abis = await channel.invokeMethod<List<Object?>>('supportedAbis');
      if (abis == null) return const <String>[];
      return List<String>.unmodifiable(abis.whereType<String>());
    } on MissingPluginException {
      return const <String>[];
    } on PlatformException {
      return const <String>[];
    }
  }

  @override
  Future<UpdateInstallResult> installApk(String path) async {
    try {
      await channel.invokeMethod<void>('installApk', <String, Object?>{
        'path': path,
      });
      return const UpdateInstallResult.launched();
    } on MissingPluginException {
      return const UpdateInstallResult.failed(UpdateInstallFailure.unsupported);
    } on PlatformException catch (error) {
      return UpdateInstallResult.failed(
        _failureFor(error.code),
        detail: error.message,
      );
    } on Object catch (error) {
      return UpdateInstallResult.failed(
        UpdateInstallFailure.failed,
        detail: error.toString(),
      );
    }
  }

  @override
  Future<bool> openInstallSettings() async {
    try {
      await channel.invokeMethod<void>('openInstallSettings');
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }
}

UpdateInstallFailure _failureFor(String code) => switch (code) {
  'permissionDenied' => UpdateInstallFailure.permissionDenied,
  'signatureMismatch' => UpdateInstallFailure.signatureMismatch,
  'fileMissing' => UpdateInstallFailure.fileMissing,
  'noInstaller' => UpdateInstallFailure.noInstaller,
  'unsupported' => UpdateInstallFailure.unsupported,
  _ => UpdateInstallFailure.failed,
};
