// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:libtailcat/libtailcat.dart';

/// What one `discoPing` reported: how this device reaches the server right
/// now, and how long a probe took.
final class TunnelPath {
  /// Creates a path snapshot.
  const TunnelPath({
    required this.latency,
    required this.direct,
    this.endpoint,
    this.relayCode,
    this.relayRegionId = 0,
  });

  /// Converts a library report.
  factory TunnelPath.fromLibrary(TailcatPath path) => TunnelPath(
    latency: path.latency,
    direct: path.isDirect,
    endpoint: path.endpoint,
    relayCode: path.derpRegionCode,
    relayRegionId: path.derpRegionId,
  );

  /// Round-trip time of the probe.
  final Duration latency;

  /// Whether packets go device to device rather than through a relay.
  final bool direct;

  /// The server's `ip:port` when [direct]; null otherwise.
  final String? endpoint;

  /// The relay region code (such as `hkg`) when relayed.
  final String? relayCode;

  /// The numeric relay region id when relayed.
  final int relayRegionId;

  /// A short label for the relay: its code, upper-cased, or its id.
  String get relayLabel {
    final code = relayCode;
    if (code != null && code.isNotEmpty) return code.toUpperCase();
    return relayRegionId == 0 ? 'DERP' : 'DERP $relayRegionId';
  }

  @override
  String toString() => direct
      ? 'TunnelPath(direct via $endpoint, $latency)'
      : 'TunnelPath(relayed via $relayLabel, $latency)';
}
