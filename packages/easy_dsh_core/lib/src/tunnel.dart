// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:libtailcat/libtailcat.dart';

import 'errors.dart';
import 'model.dart';
import 'path.dart';

/// The half of a tunnel session the core needs: open sockets to the far side
/// and ask the library how the path is doing. Implementations hand back real
/// [Socket]s, so the forwarder can splice bytes without knowing about
/// tailcat at all.
abstract interface class TunnelClient {
  /// The public node key this client presents; the server may allowlist it.
  String get publicKey;

  /// Opens a TCP connection to [port] on the server.
  Future<Socket> connect({required int port, Duration? timeout});

  /// Probes the path, and nudges NAT traversal while doing it.
  Future<TunnelPath> probe({Duration? timeout});

  /// Round-trip time to the relay, for the detail line under the trace.
  Future<Duration> relayPing({Duration? timeout});

  /// Closes the tunnel and every socket opened through it.
  Future<void> close();
}

/// Builds the client for one saved server. Throws [TunnelOpenException] when
/// the address or the stored key is unusable.
typedef TunnelClientFactory = TunnelClient Function(SavedServer server);

/// Public metadata a client can read from an address without touching the
/// network: the server's own public key, its relay, and whether the address
/// carries a pre-shared key.
final class AddressInfo {
  /// Creates the metadata snapshot.
  const AddressInfo({
    required this.publicKey,
    required this.regionId,
    required this.hasPresharedKey,
    required this.selfContained,
  });

  /// The server's public node key.
  final String publicKey;

  /// The relay region the address pins, or 0 when it embeds regions.
  final int regionId;

  /// Whether the address contains a pre-shared key.
  final bool hasPresharedKey;

  /// Whether the address carries its own relay list, needing no relay map.
  final bool selfContained;

  @override
  String toString() =>
      'AddressInfo(regionId: $regionId, psk: $hasPresharedKey, '
      'selfContained: $selfContained)';
}

/// Reads an address's public metadata with the local library.
///
/// Throws [TunnelOpenException] with [SessionFailure.addressRejected] for a
/// malformed address, or [SessionFailure.libraryMissing] when the native
/// library is unavailable.
AddressInfo describeAddress(String address) {
  final TailcatAddressInfo info;
  try {
    info = TailcatAddress(address).parse();
  } on TailcatArgumentException catch (error) {
    throw TunnelOpenException(SessionFailure.addressRejected, error.message);
  } on TailcatException catch (error) {
    throw TunnelOpenException(SessionFailure.libraryMissing, error.message);
  }
  return AddressInfo(
    publicKey: info.publicKey,
    regionId: info.regionId,
    hasPresharedKey: info.hasPresharedKey,
    selfContained: info.isSelfContained,
  );
}

/// A [TunnelClient] backed by the tailcat library.
final class LiveTunnelClient implements TunnelClient {
  LiveTunnelClient._(this._client);

  /// Opens a client for [server], classifying the two possible config errors
  /// before any network I/O happens.
  factory LiveTunnelClient.open(SavedServer server) {
    try {
      TailcatAddress(server.address).parse();
    } on TailcatArgumentException catch (error) {
      throw TunnelOpenException(SessionFailure.addressRejected, error.message);
    } on TailcatException catch (error) {
      throw TunnelOpenException(SessionFailure.libraryMissing, error.message);
    }
    final TailcatClient client;
    try {
      client = TailcatClient(
        TailcatClientConfig(
          address: TailcatAddress(server.address),
          privateKey: TailcatPrivateKey(server.privateKey),
        ),
      );
    } on TailcatArgumentException catch (error) {
      throw TunnelOpenException(SessionFailure.keyRejected, error.message);
    } on TailcatException catch (error) {
      throw TunnelOpenException(SessionFailure.libraryMissing, error.message);
    }
    return LiveTunnelClient._(client);
  }

  final TailcatClient _client;

  @override
  String get publicKey => _client.publicKey;

  @override
  Future<Socket> connect({required int port, Duration? timeout}) =>
      _client.connect(port: port, timeout: timeout);

  @override
  Future<TunnelPath> probe({Duration? timeout}) async =>
      TunnelPath.fromLibrary(await _client.discoPing(timeout: timeout));

  @override
  Future<Duration> relayPing({Duration? timeout}) =>
      _client.ping(timeout: timeout);

  @override
  Future<void> close() => _client.close(drain: false);
}
