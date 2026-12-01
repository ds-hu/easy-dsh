// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:libtailcat/libtailcat.dart';

/// A stable, localizable reason a connection could not come up or stay up.
/// The app maps these to sentences; the core never produces user-facing text.
enum SessionFailure {
  /// The address does not parse: a typo or a truncated scan.
  addressRejected,

  /// The stored client key does not parse.
  keyRejected,

  /// No loopback port could be bound for the browser.
  localPortBusy,

  /// The relay could not be reached within the connect timeout.
  relayUnreachable,

  /// The tunnel came up and then failed, or the peer went away.
  networkFailed,

  /// The native library is missing or unusable on this build.
  libraryMissing,

  /// The session was stopped while it was starting.
  cancelled,

  /// A direct address answered nothing: wrong host, port or network.
  hostUnreachable,

  /// The direct address answered too slowly.
  hostTimeout,

  /// The direct address speaks HTTPS with a certificate this device rejects.
  tlsRejected,

  /// A local environment is needed but was never installed on this device.
  localNotInstalled,

  /// The local runtime or `dsh web` could not be started.
  localStartFailed,

  /// This build cannot deploy DSH locally.
  localUnsupported,

  /// Something the core does not recognize.
  unknown,
}

/// Thrown by a `TunnelClient` factory when it can already tell why the
/// connection cannot be attempted.
final class TunnelOpenException implements Exception {
  /// Creates the exception.
  const TunnelOpenException(this.failure, this.detail);

  /// A stable reason.
  final SessionFailure failure;

  /// A short technical detail, shown behind a "details" affordance.
  final String detail;

  @override
  String toString() => 'TunnelOpenException(${failure.name}: $detail)';
}

/// Maps a thrown object onto a [SessionFailure]. The tailcat exception
/// hierarchy is sealed, so this branches on types and never on messages.
SessionFailure classifyTunnelFailure(Object error) {
  if (error is TunnelOpenException) return error.failure;
  return switch (error) {
    TailcatArgumentException() => SessionFailure.addressRejected,
    TailcatTimeoutException() => SessionFailure.relayUnreachable,
    TailcatClosedException() => SessionFailure.cancelled,
    TailcatCancelledException() => SessionFailure.cancelled,
    TailcatFailureException() => SessionFailure.networkFailed,
    _ => SessionFailure.unknown,
  };
}

/// A short technical description of [error] for the details line.
String describeTunnelFailure(Object error) => switch (error) {
  TunnelOpenException(:final detail) => detail,
  TailcatException(:final message) => message,
  _ => error.toString(),
};
