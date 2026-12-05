// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'background_run_platform.dart';
import 'background_run_store.dart';

/// The stable error code when the platform refused to start or stop the
/// keep-alive. The UI turns it into a sentence; the technical reason is not
/// kept because the platform is free to change it.
const String _failureCode = 'background_failed';

/// The app-side opt-in state machine for keeping Easy DSH running after it is
/// backgrounded.
///
/// It owns the user's preference ([BackgroundRunStore]) and the platform
/// keep-alive ([BackgroundRunPlatform]). The opt-in belongs to the whole app,
/// not to one connection or one local DSH: turning it on holds this process
/// (Android's foreground service, iOS's silent audio) and starts no server and
/// no DSH. The local server's lifecycle is pushed in with [syncLocalServer]
/// only so a running `dsh web` can also hold the CPU; a remote connection does
/// not need that.
final class BackgroundRunController extends ChangeNotifier {
  /// Creates a controller over [platform] and [store].
  ///
  /// [platform] talks to the native side; [store] remembers the choice. Call
  /// [init] once before the controller is used by the UI.
  BackgroundRunController({
    required BackgroundRunPlatform platform,
    required BackgroundRunStore store,
    // The dependencies stay private; the controller's surface is its state.
    // ignore: prefer_initializing_formals
  }) : _platform = platform,
       // ignore: prefer_initializing_formals
       _store = store;

  final BackgroundRunPlatform _platform;
  final BackgroundRunStore _store;

  bool _supported = false;
  bool _authorized = false;
  bool _enabled = false;
  bool _active = false;
  bool _busy = false;
  bool _disposed = false;
  bool _statusKnown = false;
  bool _notificationsGranted = false;
  bool _batteryUnrestricted = false;
  bool _localServerRunning = false;
  bool _serviceHoldsCpu = false;
  String? _errorCode;

  /// The ongoing notification's text, remembered from the last [enable] so a
  /// keep-alive started later by [syncLocalServer] can name the app the same
  /// way. Null until the user opted in in this process.
  String? _notificationTitle;
  String? _notificationBody;

  /// Serializes reconciliations so a stop that arrives while a start is in
  /// flight cannot leave the service running.
  Future<void>? _reconcileInFlight;

  /// Whether this platform can keep the app running in the background
  /// (Android's foreground service, iOS's silent-audio keep-alive).
  bool get supported => _supported;

  /// Whether the user opted in. The preference survives app restarts.
  bool get enabled => _enabled;

  /// Whether the app-wide platform keep-alive is currently running.
  bool get active => _active;

  /// Whether an opt-in, opt-out or permission request is in flight.
  bool get busy => _busy;

  /// Whether the app may post its ongoing notification.
  ///
  /// Only a UI hint: Android 13+ runs the keep-alive with the notification
  /// hidden when the permission is denied, so background running still works
  /// and the Settings page offers the permission again.
  bool get notificationsGranted => _notificationsGranted;

  /// Whether the app is exempt from battery optimisation (Android).
  bool get batteryUnrestricted => _batteryUnrestricted;

  /// The stable failure code when the last operation failed, else null.
  String? get errorCode => _errorCode;

  /// Reads the stored preference and the platform's support/permission state.
  ///
  /// Safe to call again to refresh, which the app shell does when the
  /// app resumes from a system settings page; a read never marks the
  /// controller busy, so the opt-in buttons stay usable. Ends by re-applying
  /// the keep-alive state, which stops a service whose permission was revoked
  /// in settings.
  Future<void> init() async {
    if (_busy) return;
    _errorCode = null;
    try {
      _enabled = await _store.readEnabled();
    } on Object {
      // A broken preference reads as "off": that starts nothing, and the
      // platform state below is still worth reading.
      _enabled = false;
    }
    try {
      _applyStatus(await _platform.status());
      _statusKnown = true;
    } on Object {
      _errorCode = _failureCode;
    }
    _notify();
    // Re-apply the current truth: a service permission revoked in settings
    // must not leave a keep-alive running, and an opt-in turned on in an
    // earlier run starts once the notification text is known.
    await _reconcileService();
  }

  /// Turns optional background running on and asks for the consent the
  /// platform requires.
  ///
  /// [notificationTitle] and [notificationBody] are the ongoing notification's
  /// text, supplied by the UI so this class needs no user-facing strings. The
  /// keep-alive starts as soon as the consents are answered; no local server
  /// has to be running, and none is started. A denied notification permission
  /// does not fail the opt-in nor hold the keep-alive back (Android runs the
  /// service with a hidden notification); it only reports
  /// [notificationsGranted] as false so the UI can offer the permission
  /// again.
  Future<void> enable({
    required String notificationTitle,
    required String notificationBody,
  }) async {
    if (!_statusKnown) await init();
    if (_busy || _enabled || !_supported || _disposed) return;
    _busy = true;
    _errorCode = null;
    _notificationTitle = notificationTitle;
    _notificationBody = notificationBody;
    _notify();
    try {
      // These asks must happen while the activity is visible: Android shows
      // the notification permission dialog and the battery-optimisation
      // dialog here. Denials are answers, not failures.
      final notifications = await _platform.requestNotifications();
      final battery = await _platform.requestBatteryExemption();
      _enabled = true;
      await _writeEnabled(true);
      await _refreshStatus(notifications: notifications, battery: battery);
      await _reconcileService();
    } on Object {
      _errorCode = _failureCode;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Turns the opt-in off and stops the keep-alive.
  Future<void> disable() async {
    if (_busy) return;
    if (!_enabled && !_active) return;
    _busy = true;
    _errorCode = null;
    _notify();
    try {
      _enabled = false;
      await _writeEnabled(false);
      await _stopService();
    } on Object {
      _errorCode = _failureCode;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Re-asks for the permissions the user has not granted yet, then re-applies
  /// the keep-alive state. A no-op when the opt-in is off.
  Future<void> grantMissingPermission() async {
    if (_busy || !_enabled) return;
    _busy = true;
    _errorCode = null;
    _notify();
    try {
      var notifications = _notificationsGranted;
      var battery = _batteryUnrestricted;
      if (!notifications) {
        notifications = await _platform.requestNotifications();
      }
      if (!battery) battery = await _platform.requestBatteryExemption();
      await _refreshStatus(notifications: notifications, battery: battery);
      await _reconcileService();
    } on Object {
      _errorCode = _failureCode;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Opens the system battery-settings page.
  ///
  /// Android reports the new exemption only when the app comes back, so [init]
  /// re-reads the state on resume.
  Future<void> openBatterySettings() async {
    _errorCode = null;
    try {
      final opened = await _platform.openBatterySettings();
      if (!opened) _errorCode = _failureCode;
    } on Object {
      _errorCode = _failureCode;
    }
    _notify();
  }

  /// Tells the controller whether a local `dsh web` server is running.
  ///
  /// The keep-alive is app-wide and does not depend on this; the answer only
  /// decides whether the running keep-alive also holds a CPU wake lock, which
  /// a local Linux guest needs and a remote connection does not. The model
  /// calls this on every local phase change. It never starts the server, is
  /// idempotent, is serialized with any opt-in/opt-out in flight, and never
  /// throws: a platform refusal only shows up in [errorCode].
  Future<void> syncLocalServer({required bool running}) {
    _localServerRunning = running;
    return _enqueue(_reconcileService);
  }

  /// Sets the localized ongoing-notification text.
  ///
  /// The app shell calls this once the locale is known, because a persisted
  /// opt-in can start the keep-alive before the user touches the enable button
  /// in this process. Safe to call repeatedly: only changed text refreshes a
  /// running notification (re-activating is idempotent), and a refusal is
  /// recorded in [errorCode] like any other platform failure.
  void setNotificationTexts({required String title, required String body}) {
    final changed = title != _notificationTitle || body != _notificationBody;
    _notificationTitle = title;
    _notificationBody = body;
    if (!changed) return;
    if (_active) {
      unawaited(_enqueue(_refreshNotification));
    } else if (_enabled && _supported) {
      // A persisted opt-in is adopted before the first frame, when the locale
      // (and therefore the notification text) is not known yet. The first
      // localized text is what starts the keep-alive then.
      unawaited(_enqueue(_reconcileService));
    }
  }

  /// Releases the listeners.
  ///
  /// The keep-alive is deliberately left alone: it belongs to the app, not to
  /// the widget tree, and [disable] is what stops it. Stopping it here would
  /// end background running exactly when the app is going away.
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Queues [action] behind any reconciliation already in flight.
  ///
  /// Keeps a start and a stop from racing each other when the server lifecycle
  /// and a permission answer arrive close together.
  Future<void> _enqueue(Future<void> Function() action) {
    final previous = _reconcileInFlight;
    final result = _runAfter(previous, action);
    _reconcileInFlight = result;
    return result.whenComplete(() {
      if (identical(_reconcileInFlight, result)) _reconcileInFlight = null;
    });
  }

  Future<void> _runAfter(
    Future<void>? previous,
    Future<void> Function() action,
  ) async {
    if (previous != null) {
      try {
        await previous;
      } on Object {
        // The previous pass reports its own failure through [errorCode].
      }
    }
    if (_disposed || _busy) return;
    await action();
  }

  /// Refreshes a running keep-alive's notification with the latest texts.
  Future<void> _refreshNotification() async {
    if (!_active) return;
    await _activateService();
  }

  /// Starts, updates or stops the platform keep-alive to match the opt-in.
  ///
  /// The keep-alive belongs to the app, so a local server is not required:
  /// the opt-in alone holds the process. [syncLocalServer] only changes the
  /// wake-lock hint, which is why a running keep-alive is re-activated when
  /// that hint changes. Never throws: a refusal is recorded in [errorCode]
  /// and the preference is kept, so the next permission grant or lifecycle
  /// event retries.
  Future<void> _reconcileService() async {
    if (_disposed) return;
    // `authorized` is the platform's service permission, not the notification
    // permission: a hidden notification must not stop the app from being
    // held. Notification state is a UI hint only (see [notificationsGranted]).
    final shouldRun = _enabled && _supported && _authorized;
    if (!shouldRun) {
      if (_active) await _stopService();
      return;
    }
    if (_active) {
      if (_serviceHoldsCpu == _localServerRunning) return;
      await _activateService();
      return;
    }
    // A foreground service with an empty notification is worse than a short
    // delay: wait for the first localized text (set from the first frame).
    if (_notificationTitle == null || _notificationBody == null) return;
    await _activateService();
  }

  /// Starts the keep-alive, or updates a running one's text and CPU hint.
  ///
  /// A failed first start leaves nothing running; a failed update leaves the
  /// previous service and notification in place, so a transient refusal does
  /// not silently end background running.
  Future<void> _activateService() async {
    final wasActive = _active;
    // The hint the platform is actually given. The local server can start or
    // stop while the call is in flight, and a later sync compares against this
    // value to decide whether the service needs another update; recording the
    // newest hint instead would make that comparison skip the update.
    final holdCpu = _localServerRunning;
    try {
      await _platform.activate(
        title: _notificationTitle ?? '',
        body: _notificationBody ?? '',
        holdCpu: holdCpu,
      );
      _active = true;
      _serviceHoldsCpu = holdCpu;
      _errorCode = null;
    } on Object {
      if (!wasActive) _active = false;
      _errorCode = _failureCode;
    }
    _notify();
  }

  Future<void> _stopService() async {
    try {
      await _platform.deactivate();
    } on Object {
      // A service that is already gone is not a failure; the preference is off
      // and the system reclaims the notification with the process.
    }
    _active = false;
    _serviceHoldsCpu = false;
    _errorCode = null;
    _notify();
  }

  /// Re-reads the platform status after a permission ask.
  ///
  /// The ask answer is ORed in because some platforms report the grant only on
  /// the next status query; a failed read keeps the previous snapshot.
  Future<void> _refreshStatus({bool? notifications, bool? battery}) async {
    try {
      _applyStatus(await _platform.status());
      _statusKnown = true;
    } on Object {
      // Keep the previous snapshot; the asks answered what they could.
    }
    if (notifications == true) _notificationsGranted = true;
    if (battery == true) _batteryUnrestricted = true;
  }

  void _applyStatus(BackgroundRunStatus status) {
    _supported = status.supported;
    _authorized = status.authorized;
    _notificationsGranted = status.notificationsGranted;
    _batteryUnrestricted = status.batteryUnrestricted;
  }

  Future<void> _writeEnabled(bool enabled) async {
    try {
      await _store.writeEnabled(enabled);
    } on Object {
      // The preference is best effort: losing it only means the user is asked
      // once more after a restart; this session still follows the switch.
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }
}
