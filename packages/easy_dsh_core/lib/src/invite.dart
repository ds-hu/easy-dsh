// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

/// Why an invite could not be read.
enum InviteProblem {
  /// Nothing was pasted or scanned.
  empty,

  /// The text did not contain anything shaped like a tailcat address.
  noAddress,

  /// A candidate address was found but rejected by the local shape checks.
  malformed,
}

/// A scan or paste turned into the one thing a server shares: its tailcat
/// address. The address is a capability; the app stores it the way it stores
/// a password.
final class Invite {
  /// Creates an invite.
  const Invite({required this.address, this.label});

  /// Reads an invite out of [input]: a bare address, a QR payload that wraps
  /// one in JSON or an `easydsh://` link, or text that merely contains one.
  ///
  /// Throws [InviteException] when no address can be found.
  factory Invite.parse(String input) {
    final text = input.trim();
    if (text.isEmpty) throw const InviteException(InviteProblem.empty);

    final wrapped = _fromJson(text) ?? _fromUri(text);
    if (wrapped != null) {
      // A richer payload is still an address carrier: a wrong scheme or a
      // nonsense value must read as a malformed invite, not reach the tunnel
      // and fail there.
      if (!_hasPlausibleShape(wrapped.address)) {
        throw const InviteException(InviteProblem.malformed);
      }
      return wrapped;
    }

    final candidate = _findAddress(text);
    if (candidate == null) throw const InviteException(InviteProblem.noAddress);
    if (!_hasPlausibleShape(candidate)) {
      throw const InviteException(InviteProblem.malformed);
    }
    return Invite(address: candidate);
  }

  /// The `tc…` address the server printed. Secret.
  final String address;

  /// A name the offer carried, when the QR or paste was a richer payload.
  /// The official panel encodes the bare address, so this is usually null.
  final String? label;

  /// Reads a JSON payload that wraps an address, or null.
  static Invite? _fromJson(String text) {
    if (!text.startsWith('{')) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final address = switch (decoded['address'] ?? decoded['url']) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    if (address == null) return null;
    final label = switch (decoded['name'] ?? decoded['label']) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    return Invite(address: address, label: label);
  }

  static Invite? _fromUri(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    if (!const {'easydsh', 'dsh', 'tailcat'}.contains(uri.scheme)) return null;
    final parameters = uri.queryParameters;
    final address = parameters['address'] ?? uri.path.replaceFirst('/', '');
    if (address.trim().isEmpty) return null;
    final label = parameters['name']?.trim();
    return Invite(
      address: address.trim(),
      label: label == null || label.isEmpty ? null : label,
    );
  }

  /// Finds the longest run that looks like an address in surrounding text,
  /// so a paste of "tailcat forward tc… 18080:13080" still works.
  static String? _findAddress(String text) {
    final match = RegExp(r'(?<![A-Za-z0-9_\-])tc[A-Za-z0-9_\-=]+')
        .allMatches(text)
        .fold<String?>(null, (best, match) {
          final value = match.group(0);
          if (value == null) return best;
          return best == null || value.length > best.length ? value : best;
        });
    return match;
  }

  /// A cheap local check; the library validates the address for real when the
  /// session starts (and `TailcatAddress.parse()` can be used before saving).
  static bool _hasPlausibleShape(String value) =>
      value.length >= 16 &&
      value.length <= 8192 &&
      value.startsWith('tc') &&
      !value.contains(RegExp(r'\s')) &&
      !value.contains('..');

  @override
  String toString() => 'Invite(${label == null ? '' : '$label, '}<redacted>)';
}

/// Thrown when no usable invite is found in what the user offered.
final class InviteException implements Exception {
  /// Creates the exception with a stable [problem].
  const InviteException(this.problem);

  /// A stable, localizable reason.
  final InviteProblem problem;

  @override
  String toString() => 'InviteException(${problem.name})';
}
