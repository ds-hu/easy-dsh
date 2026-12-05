// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/services.dart';

/// What a platform currently allows for optional background running.
///
/// A plain value object: the controller keeps the latest one and the UI reads
/// it to decide which permission hints to show. Every field is false on a
/// platform that cannot keep the app in the background at all.
final class BackgroundRunStatus {
  /// Creates a status snapshot.
  const BackgroundRunStatus({
    required this.supported,
    required this.authorized,
    required this.notificationsGranted,
    required this.batteryUnrestricted,
  });

  /// Whether this platform can keep the app running in the background
  /// (Android's foreground service, iOS's silent-audio keep-alive).
  final bool supported;

  /// Whether the platform can start the keep-alive at all: its service
  /// permission is in place and no device policy forbids it.
  ///
  /// Notification permission is deliberately not part of this: Android 13+
  /// runs a foreground service with its notification hidden when the
  /// permission is denied, so a denial must not silently disable background
  /// running. [notificationsGranted] is the UI hint for that case.
  final bool authorized;

  /// Whether the app may post its ongoing notification. False only means
  /// Android may hide the background-running notification, so the UI offers
  /// the permission again instead of treating the opt-in as failed.
  final bool notificationsGranted;

  /// Whether the app is exempt from battery optimisation (Android only; true
  /// where the question does not apply, so the hint never appears without an
  /// action behind it).
  final bool batteryUnrestricted;

  @override
  String toString() =>
      'BackgroundRunStatus(supported: $supported, authorized: $authorized, '
      'notificationsGranted: $notificationsGranted, '
      'batteryUnrestricted: $batteryUnrestricted)';
}

/// The platform calls optional background running needs.
///
/// Implemented by [ChannelBackgroundRunPlatform] over the
/// `easy_dsh/background` channel and by fakes in tests, so the controller
/// never needs a device. The methods mirror the two native sides (Android's
/// foreground service and iOS's audio keep-alive); methods without an answer
/// return a bool and never throw.
abstract interface class BackgroundRunPlatform {
  /// Reads the current support and permission situation.
  Future<BackgroundRunStatus> status();

  /// Asks for the notification permission (Android 13+; on older Android
  /// versions this reports the current state, and on iOS it is a no-op that
  /// reports true). Returns whether notifications are allowed afterwards.
  Future<bool> requestNotifications();

  /// Asks Android to exempt the app from battery optimisation.
  ///
  /// The system dialog cannot always report its result synchronously; the
  /// platform then answers the state as the dialog closed, and the caller may
  /// re-read [status] later. A no-op returning true on iOS.
  Future<bool> requestBatteryExemption();

  /// Opens the system page where the battery optimisation can be changed.
  ///
  /// Returns false when no such page could be opened; never throws.
  Future<bool> openBatterySettings();

  /// Starts the background keep-alive with the given ongoing-notification
  /// text.
  ///
  /// [holdCpu] asks the platform to keep the CPU awake as well; the controller
  /// sets it only while a local `dsh web` server runs, because the Linux guest
  /// needs the CPU and a remote connection does not. Platforms without a
  /// wake lock ignore it.
  ///
  /// Throws [PlatformException] when the platform refuses (for example
  /// Android 12+ refusing a foreground service that was not started while the
  /// app was visible); the controller turns that into its error code.
  Future<void> activate({
    required String title,
    required String body,
    required bool holdCpu,
  });

  /// Stops the background keep-alive. A keep-alive that is already gone is not
  /// an error.
  Future<void> deactivate();
}

/// The production [BackgroundRunPlatform], backed by the
/// `easy_dsh/background` method channel.
///
/// The native side is `android/.../BackgroundRunChannel.kt` on Android and
/// `ios/Runner/BackgroundKeepAlive.swift` on iOS. The channel only exists on
/// those two platforms; everywhere else every query answers "unsupported"
/// instead of failing, so the Settings page can show the truth without a
/// platform switch of its own.
final class ChannelBackgroundRunPlatform implements BackgroundRunPlatform {
  /// Creates the wrapper.
  ///
  /// [mobile] overrides the platform test so unit tests can exercise the
  /// channel parsing on a desktop test host; production leaves it null.
  const ChannelBackgroundRunPlatform({bool? mobile})
    // The override stays private so production cannot set it.
    // ignore: prefer_initializing_formals
    : _mobile = mobile;

  /// The channel the native sides answer on.
  static const MethodChannel channel = MethodChannel('easy_dsh/background');

  /// The platform override for tests; null means "ask dart:io".
  final bool? _mobile;

  /// The answer for a platform or a build without the native side.
  static const BackgroundRunStatus _unsupported = BackgroundRunStatus(
    supported: false,
    authorized: false,
    notificationsGranted: false,
    batteryUnrestricted: false,
  );

  bool get _isMobile => _mobile ?? (Platform.isAndroid || Platform.isIOS);

  @override
  Future<BackgroundRunStatus> status() async {
    if (!_isMobile) return _unsupported;
    try {
      final value = await channel.invokeMethod<Map<Object?, Object?>>('status');
      return _parseStatus(value);
    } on MissingPluginException {
      return _unsupported;
    } on PlatformException {
      return _unsupported;
    } on Object {
      return _unsupported;
    }
  }

  @override
  Future<bool> requestNotifications() async {
    if (!_isMobile) return false;
    try {
      return await channel.invokeMethod<bool>('requestNotifications') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> requestBatteryExemption() async {
    if (!_isMobile) return false;
    try {
      return await channel.invokeMethod<bool>('requestBatteryExemption') ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> openBatterySettings() async {
    if (!_isMobile) return false;
    try {
      return await channel.invokeMethod<bool>('openBatterySettings') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> activate({
    required String title,
    required String body,
    required bool holdCpu,
  }) async {
    if (!_isMobile) {
      // The controller only activates supported platforms; reaching this on a
      // desktop build means the wiring is wrong, so report instead of silently
      // pretending something is keeping the app alive.
      throw PlatformException(
        code: 'unsupported',
        message: 'background running has no native side on this platform',
      );
    }
    await channel.invokeMethod<void>('activate', <String, Object?>{
      'title': title,
      'body': body,
      'holdCpu': holdCpu,
    });
  }

  @override
  Future<void> deactivate() async {
    if (!_isMobile) return;
    try {
      await channel.invokeMethod<void>('deactivate');
    } on MissingPluginException {
      // The engine went away; nothing is left to stop.
    } on PlatformException {
      // Stopping is best effort: the preference is already off and the system
      // reclaims the notification with the process.
    }
  }

  /// Reads the native status map, treating anything unexpected as unsupported.
  ///
  /// A supported platform that lost one flag reports false for it; that only
  /// hides a hint, so it is safe to take the map at face value. A map without
  /// `authorized` holds the keep-alive back, which is the conservative answer
  /// for a native side that cannot say it may start a service.
  static BackgroundRunStatus _parseStatus(Map<Object?, Object?>? value) {
    if (value == null) return _unsupported;
    bool flag(String key) => value[key] == true;
    final supported = flag('supported');
    return BackgroundRunStatus(
      supported: supported,
      authorized: supported && flag('authorized'),
      notificationsGranted: flag('notificationsGranted'),
      batteryUnrestricted: flag('batteryUnrestricted'),
    );
  }
}
