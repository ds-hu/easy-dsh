// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh/src/background/background_run_platform.dart';
import 'package:easy_dsh/src/background/background_run_store.dart';

/// A status for a supported platform, with every hint positive unless a test
/// says otherwise.
BackgroundRunStatus backgroundStatus({
  bool supported = true,
  bool authorized = true,
  bool notificationsGranted = true,
  bool batteryUnrestricted = true,
}) => BackgroundRunStatus(
  supported: supported,
  authorized: authorized,
  notificationsGranted: notificationsGranted,
  batteryUnrestricted: batteryUnrestricted,
);

/// A fake [BackgroundRunPlatform]: scripted answers, recorded calls, no device.
final class FakeBackgroundRunPlatform implements BackgroundRunPlatform {
  /// Creates the fake over [statusValue].
  FakeBackgroundRunPlatform({BackgroundRunStatus? statusValue})
    : statusValue = statusValue ?? backgroundStatus();

  /// What [status] answers; a test can replace it between calls.
  BackgroundRunStatus statusValue;

  /// What [requestNotifications] answers.
  bool notificationsAnswer = true;

  /// What [requestBatteryExemption] answers.
  bool batteryAnswer = true;

  /// What [openBatterySettings] answers.
  bool settingsAnswer = true;

  /// The notification texts and CPU hint passed to every [activate], in order.
  final List<({String title, String body, bool holdCpu})> activations = [];

  /// Every method the controller called, in order.
  final List<String> calls = [];

  /// How often [deactivate] ran.
  int deactivations = 0;

  /// How often [requestNotifications] ran.
  int notificationRequests = 0;

  /// How often [requestBatteryExemption] ran.
  int batteryRequests = 0;

  /// How often [openBatterySettings] ran.
  int settingsRequests = 0;

  /// When set, [status] throws it.
  Object? statusError;

  /// When set, [activate] throws it.
  Object? activateError;

  /// When set, [activate] records the call and then waits for this to complete;
  /// a test can hold one activation in flight while it changes the state.
  Completer<void>? activateGate;

  /// When set, [requestNotifications] and [requestBatteryExemption] throw it.
  Object? requestError;

  @override
  Future<BackgroundRunStatus> status() async {
    calls.add('status');
    final error = statusError;
    if (error != null) throw error;
    return statusValue;
  }

  @override
  Future<bool> requestNotifications() async {
    calls.add('requestNotifications');
    final error = requestError;
    if (error != null) throw error;
    notificationRequests++;
    return notificationsAnswer;
  }

  @override
  Future<bool> requestBatteryExemption() async {
    calls.add('requestBatteryExemption');
    final error = requestError;
    if (error != null) throw error;
    batteryRequests++;
    return batteryAnswer;
  }

  @override
  Future<bool> openBatterySettings() async {
    calls.add('openBatterySettings');
    settingsRequests++;
    return settingsAnswer;
  }

  @override
  Future<void> activate({
    required String title,
    required String body,
    required bool holdCpu,
  }) async {
    calls.add('activate');
    final error = activateError;
    if (error != null) throw error;
    activations.add((title: title, body: body, holdCpu: holdCpu));
    final gate = activateGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> deactivate() async {
    calls.add('deactivate');
    deactivations++;
  }
}

/// An in-memory [BackgroundRunStore]: the preference and its write history.
final class MemoryBackgroundRunStore implements BackgroundRunStore {
  /// Creates a store, optionally already holding [enabled].
  MemoryBackgroundRunStore({this.enabled = false});

  /// The stored preference, visible to the test.
  bool enabled;

  /// Every value written, in order.
  final List<bool> writes = [];

  /// When set, [readEnabled] throws it.
  Object? readError;

  @override
  Future<bool> readEnabled() async {
    final error = readError;
    if (error != null) throw error;
    return enabled;
  }

  @override
  Future<void> writeEnabled(bool enabled) async {
    this.enabled = enabled;
    writes.add(enabled);
  }
}
