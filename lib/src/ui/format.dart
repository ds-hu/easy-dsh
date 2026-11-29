// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';

import '../../l10n/generated/app_localizations.dart';

/// The status word for [phase], in the user's language.
String statusWord(AppLocalizations l10n, SessionPhase phase) => switch (phase) {
  SessionPhase.idle => l10n.statusIdle,
  SessionPhase.connecting => l10n.statusConnecting,
  SessionPhase.online => l10n.statusOnline,
  SessionPhase.stopping => l10n.statusStopping,
  SessionPhase.failed => l10n.statusFailed,
};

/// The sentence under the trace: what the path is doing, with the figure.
String pathCaption(
  AppLocalizations l10n,
  SessionPhase phase,
  TunnelPath? path,
) {
  if (phase == SessionPhase.failed) return l10n.statusFailed;
  if (phase == SessionPhase.connecting || phase == SessionPhase.stopping) {
    return statusWord(l10n, phase);
  }
  if (phase != SessionPhase.online || path == null) return l10n.neverMeasured;
  final latency = formatLatency(path.latency);
  return path.direct
      ? l10n.latencyDirect(latency)
      : l10n.latencyRelayed(latency, path.relayLabel);
}

/// The sentence under the trace for a Harness running on this device.
///
/// There is no round trip to talk about, so this never names a latency: the
/// number would measure the loopback and mean nothing. It says what the local
/// environment is doing instead.
String localPathCaption(AppLocalizations l10n, SessionPhase phase) =>
    switch (phase) {
      SessionPhase.failed => l10n.statusFailed,
      SessionPhase.connecting ||
      SessionPhase.stopping => statusWord(l10n, phase),
      SessionPhase.online => l10n.pathLocal,
      SessionPhase.idle => l10n.statusIdle,
    };

/// The figure written on the wire in the trace.
String meterReading(SessionPhase phase, TunnelPath? path) {
  if (path != null &&
      (phase == SessionPhase.online || phase == SessionPhase.failed)) {
    return formatLatency(path.latency);
  }
  return '—';
}

/// A long address or key, shown with both ends intact.
String shortAddress(String address) => shorten(address, head: 9);

/// A long public key, shown with both ends intact.
String shortKey(String key) => shorten(key, head: 13);

/// The one-sentence explanation of [failure].
String failureSentence(AppLocalizations l10n, SessionFailure? failure) =>
    switch (failure) {
      SessionFailure.addressRejected => l10n.failureAddress,
      SessionFailure.keyRejected => l10n.failureKey,
      SessionFailure.localPortBusy => l10n.failurePort,
      SessionFailure.relayUnreachable => l10n.failureRelay,
      SessionFailure.networkFailed => l10n.failureNetwork,
      SessionFailure.libraryMissing => l10n.failureLibrary,
      SessionFailure.cancelled => l10n.failureCancelled,
      SessionFailure.hostUnreachable => l10n.failureHostUnreachable,
      SessionFailure.hostTimeout => l10n.failureHostTimeout,
      SessionFailure.tlsRejected => l10n.failureTls,
      SessionFailure.localNotInstalled => l10n.failureLocalNotInstalled,
      SessionFailure.localStartFailed => l10n.failureLocalStartFailed,
      SessionFailure.localUnsupported => l10n.failureLocalUnsupported,
      SessionFailure.unknown || null => l10n.failureUnknown,
    };
