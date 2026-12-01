// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

/// Why a pasted direct address could not be turned into a [DirectAddress].
enum DirectProblem {
  /// Nothing was pasted or scanned.
  empty,

  /// The text names a tailcat `tc…` address, which belongs to the plugin
  /// mode rather than the direct one.
  notAnAddress,

  /// The text is a URL whose scheme is neither `http` nor `https`.
  unsupportedScheme,

  /// The URL names no host.
  missingHost,

  /// The host, port or path cannot be used.
  badAddress,

  /// The input carried no launch token, and the caller requires one.
  missingToken,
}

/// Thrown by [parseDirectAddress] when the input cannot be read.
final class DirectAddressException implements Exception {
  /// Creates the exception with a stable [problem].
  const DirectAddressException(this.problem);

  /// A stable, localizable reason.
  final DirectProblem problem;

  @override
  String toString() => 'DirectAddressException(${problem.name})';
}

/// A Harness reachable at a plain HTTP(S) origin, plus the launch token its
/// printed URL carried.
///
/// The token is a process credential: the first request exchanges it for a
/// `dsh-auth-…` cookie. It is stored beside the origin but never rendered in
/// full; see [maskedToken].
final class DirectAddress {
  /// Creates an address. [origin] is expected to be a clean HTTP(S) URL;
  /// normally get one from [parseDirectAddress] instead.
  const DirectAddress({required this.origin, this.token});

  /// The server origin: scheme `http` or `https`, a host, an optional
  /// explicit port and an optional path prefix such as `/ui/`. Never a
  /// query, fragment or userinfo.
  final Uri origin;

  /// The launch token from the printed URL. Secret: never log it or show it
  /// in full.
  final String? token;

  @override
  String toString() => token == null
      ? 'DirectAddress(${directDisplay(origin)}, no token)'
      : 'DirectAddress(${directDisplay(origin)}, token <redacted>)';
}

/// Reads a direct Harness address out of what the user pasted.
///
/// Accepts the full URL `dsh web` printed (with or without `?token=…`), text
/// that merely contains such a URL, a bare `host:port` or `host` (assumed
/// `http`), and IPv6 literals such as `[::1]:3080`. A tailcat `tc…` address
/// belongs to the plugin mode and is rejected with
/// [DirectProblem.notAnAddress]; other schemes (`ftp://`, `file://`) are
/// [DirectProblem.unsupportedScheme].
///
/// Throws [DirectAddressException] with the stable reason.
DirectAddress parseDirectAddress(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const DirectAddressException(DirectProblem.empty);

  final url = _findHttpUrl(text);
  if (url != null) return _parseUrl(url);

  if (_looksLikeForeignScheme(text)) {
    throw const DirectAddressException(DirectProblem.unsupportedScheme);
  }
  if (_looksLikeTailcatAddress(text)) {
    throw const DirectAddressException(DirectProblem.notAnAddress);
  }
  return _parseBare(text);
}

/// Shortens a launch token for display: the first two and last four
/// characters around an ellipsis. Tokens too short to shorten that way are
/// masked completely.
String maskedToken(String token) {
  if (token.length < 8) return '…';
  return '${token.substring(0, 2)}…${token.substring(token.length - 4)}';
}

/// The `host[:port]` of [origin], with an IPv6 host in brackets. The default
/// port of the scheme is omitted.
String directAuthority(Uri origin) {
  final host = origin.host;
  final shownHost = host.contains(':') ? '[$host]' : host;
  return origin.hasPort ? '$shownHost:${origin.port}' : shownHost;
}

/// The authority of [origin] plus its non-root path prefix, for the saved
/// list and the trace: `app.example/ui` rather than the full URL.
String directDisplay(Uri origin) {
  final authority = directAuthority(origin);
  final path = origin.path;
  if (path.isEmpty || path == '/') return authority;
  final prefix = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  return '$authority$prefix';
}

/// A direct probe failed before an HTTP status arrived.
enum DirectProbeFailure {
  /// The connection could not be made at all.
  unreachable('unreachable'),

  /// The server accepted the connection but answered too slowly.
  timeout('timeout'),

  /// The TLS handshake was refused or the certificate did not validate.
  tlsRejected('tls_rejected'),

  /// The peer spoke something that is not HTTP.
  notHttp('not_http'),

  /// Anything the transport could not identify.
  unknown('unknown');

  const DirectProbeFailure(this.code);

  /// A stable code the app uses as a localization key; it never changes with
  /// the enum's Dart name.
  final String code;
}

/// The HTTP layer a [DirectProbe] needs, injected so the core stays free of
/// `dart:io` and tests can answer without a socket.
abstract interface class DirectProbeTransport {
  /// GETs [url] and answers within [timeout]. Failures that happen before an
  /// HTTP status is known are reported through [DirectProbeReply.failure]
  /// rather than thrown.
  Future<DirectProbeReply> get(Uri url, {required Duration timeout});
}

/// What one probe attempt saw.
final class DirectProbeReply {
  /// Creates a reply. [failure] must be null when [statusCode] is set, since
  /// an HTTP status means the connection worked.
  const DirectProbeReply({
    required this.statusCode,
    required this.body,
    required this.latency,
    required this.failure,
    this.detail,
  }) : assert(
         statusCode == null || failure == null,
         'a reply with a status did not fail before the status',
       );

  /// The HTTP status, or null when none arrived.
  final int? statusCode;

  /// The response body, at most the prefix the transport chose to read.
  final String body;

  /// How long the round trip took.
  final Duration latency;

  /// Why no status arrived; null when one did.
  final DirectProbeFailure? failure;

  /// A short technical note for the "details" affordance, such as the
  /// exception message the platform transport saw. Never shown by default.
  final String? detail;
}

/// What a [DirectProbe] learned about one [DirectAddress].
final class DirectProbeResult {
  /// Creates a result. [failure] is set only when [reachable] is false.
  const DirectProbeResult({
    required this.reachable,
    required this.isHarness,
    required this.latency,
    this.statusCode,
    this.failure,
    this.detail,
  });

  /// Whether any HTTP answer arrived: the port is up.
  final bool reachable;

  /// Whether the answer looks like a DeepSeek Harness WebUI.
  final bool isHarness;

  /// The HTTP status when there was one.
  final int? statusCode;

  /// How long the probe took.
  final Duration latency;

  /// Why nothing answered, when nothing did.
  final DirectProbeFailure? failure;

  /// A short technical note for the "details" affordance: the status code, a
  /// transport message, or the exception a thrown transport raised. Never
  /// the launch token.
  final String? detail;
}

/// Checks whether a direct address answers, before it is saved.
///
/// Any HTTP status means the port is reachable. A `401` carrying
/// `dsh web authentication required` is the normal answer from a Harness
/// without a cookie, and a `200` that mentions the Harness is one with a
/// cookie already handed out; either marks [DirectProbeResult.isHarness].
final class DirectProbe {
  /// Creates a probe over [transport]. The timeout bounds the whole request.
  DirectProbe({
    required this.transport,
    this.timeout = const Duration(seconds: 5),
  });

  /// The HTTP layer used for the probe.
  final DirectProbeTransport transport;

  /// How long one probe may take.
  final Duration timeout;

  /// Probes [address]'s origin once. A transport that throws instead of
  /// reporting a [DirectProbeReply.failure] is caught here: the result is
  /// [DirectProbeFailure.unknown] with the exception text in
  /// [DirectProbeResult.detail].
  Future<DirectProbeResult> check(DirectAddress address) async {
    final stopwatch = Stopwatch()..start();
    try {
      final reply = await transport
          .get(address.origin, timeout: timeout)
          .timeout(timeout);
      final statusCode = reply.statusCode;
      if (statusCode == null) {
        return DirectProbeResult(
          reachable: false,
          isHarness: false,
          latency: reply.latency,
          failure: reply.failure ?? DirectProbeFailure.unknown,
          detail: reply.detail,
        );
      }
      final body = reply.body.toLowerCase();
      return DirectProbeResult(
        reachable: true,
        isHarness: _isHarness(statusCode, body),
        latency: reply.latency,
        statusCode: statusCode,
        detail: reply.detail,
      );
    } on TimeoutException {
      return DirectProbeResult(
        reachable: false,
        isHarness: false,
        latency: stopwatch.elapsed,
        failure: DirectProbeFailure.timeout,
        detail: 'no answer within ${timeout.inMilliseconds} ms',
      );
    } on Exception catch (error) {
      return DirectProbeResult(
        reachable: false,
        isHarness: false,
        latency: stopwatch.elapsed,
        failure: DirectProbeFailure.unknown,
        detail: error.toString(),
      );
    }
  }
}

bool _isHarness(int statusCode, String lowerCaseBody) {
  if (statusCode == 401 &&
      lowerCaseBody.contains('dsh web authentication required')) {
    return true;
  }
  final mentionsHarness =
      lowerCaseBody.contains('deepseek harness') ||
      lowerCaseBody.contains('dsh web');
  // A server that is up but behind a failing proxy can still be the Harness
  // on the other side of it; a 5xx page that mentions it counts.
  return mentionsHarness && (statusCode == 200 || statusCode >= 500);
}

DirectAddress _parseUrl(String raw) {
  final authority = RegExp(
    r'^(https?)://([^/?#]*)',
    caseSensitive: false,
  ).firstMatch(raw);
  if (authority == null) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  if (authority.group(2)!.trim().isEmpty) {
    throw const DirectAddressException(DirectProblem.missingHost);
  }
  final uri = Uri.tryParse(raw);
  if (uri == null) throw const DirectAddressException(DirectProblem.badAddress);
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    throw const DirectAddressException(DirectProblem.unsupportedScheme);
  }
  if (uri.host.trim().isEmpty) {
    throw const DirectAddressException(DirectProblem.missingHost);
  }
  final port = uri.hasPort ? uri.port : null;
  if (port != null && (port < 1 || port > 65535)) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  return _build(
    scheme: scheme,
    host: uri.host,
    port: port,
    pathSegments: uri.pathSegments,
    query: uri.queryParameters,
  );
}

DirectAddress _parseBare(String text) {
  if (text.contains(RegExp(r'\s'))) {
    throw const DirectAddressException(DirectProblem.notAnAddress);
  }
  final slash = text.indexOf('/');
  var authority = slash < 0 ? text : text.substring(0, slash);
  final rawPath = slash < 0 ? '' : text.substring(slash);
  final at = authority.lastIndexOf('@');
  if (at >= 0) authority = authority.substring(at + 1);
  if (authority.isEmpty) {
    throw const DirectAddressException(DirectProblem.missingHost);
  }
  if (authority.startsWith('[')) return _parseBareIpv6(authority, rawPath);

  final colon = authority.lastIndexOf(':');
  final String host;
  final int? port;
  if (colon >= 0) {
    host = authority.substring(0, colon);
    port = _parsePort(authority.substring(colon + 1));
  } else {
    host = authority;
    port = null;
  }
  if (host.isEmpty) {
    throw const DirectAddressException(DirectProblem.missingHost);
  }
  _checkHost(host);
  return _build(
    scheme: 'http',
    host: host,
    port: port,
    pathSegments: _segmentsOf(rawPath),
  );
}

DirectAddress _parseBareIpv6(String authority, String rawPath) {
  final match = RegExp(r'^\[([0-9A-Fa-f:.]+)\](?::(\d{1,5}))?$')
      .firstMatch(authority);
  if (match == null) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  final portText = match.group(2);
  return _build(
    scheme: 'http',
    host: match.group(1)!,
    port: portText == null ? null : _parsePort(portText),
    pathSegments: _segmentsOf(rawPath),
  );
}

DirectAddress _build({
  required String scheme,
  required String host,
  required int? port,
  required List<String> pathSegments,
  Map<String, String> query = const <String, String>{},
}) {
  final segments = _normalizePathSegments(pathSegments);
  final defaultPort = scheme == 'https' ? 443 : 80;
  final Uri origin;
  try {
    // Paths are built from decoded segments, never from `Uri.path`: that
    // getter is already percent-encoded, and feeding it to the constructor
    // would encode the percent signs a second time.
    origin = Uri(
      scheme: scheme,
      host: host,
      port: port == null || port == defaultPort ? null : port,
      pathSegments: segments,
    );
  } on FormatException {
    // A bracketed IPv6 literal the regex accepted but the URI parser rejects.
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  final token = _tokenFrom(query);
  return DirectAddress(origin: origin, token: token);
}

List<String> _segmentsOf(String rawPath) {
  if (rawPath.isEmpty) return const <String>[];
  try {
    return Uri.parse('http://localhost$rawPath').pathSegments;
  } on FormatException {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
}

/// `/a/b` stays `/a/b/` and `/` becomes the bare origin; empty segments from
/// repeated slashes collapse, as a path prefix never needs them.
List<String> _normalizePathSegments(List<String> segments) {
  final cleaned = <String>[
    for (final segment in segments)
      if (segment.isNotEmpty) segment,
  ];
  return cleaned.isEmpty ? const <String>[] : [...cleaned, ''];
}

String? _tokenFrom(Map<String, String> query) {
  final raw = query['token'];
  if (raw == null) return null;
  final token = raw.trim();
  return token.isEmpty ? null : token;
}

int _parsePort(String text) {
  if (!RegExp(r'^\d{1,5}$').hasMatch(text)) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  final port = int.parse(text);
  if (port < 1 || port > 65535) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
  return port;
}

void _checkHost(String host) {
  final plausible = RegExp(r'^[A-Za-z0-9_](?:[A-Za-z0-9._-]*[A-Za-z0-9_])?$')
      .hasMatch(host);
  if (!plausible) {
    throw const DirectAddressException(DirectProblem.notAnAddress);
  }
  if (host.contains('..')) {
    throw const DirectAddressException(DirectProblem.badAddress);
  }
}

String? _findHttpUrl(String text) {
  final match = RegExp(
    r'''https?://[^\s<>"'`]+''',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;
  var raw = match.group(0)!;
  const trailingPunctuation = '.,;:!?)]}\'"';
  while (raw.isNotEmpty &&
      trailingPunctuation.contains(raw.substring(raw.length - 1))) {
    raw = raw.substring(0, raw.length - 1);
  }
  return raw;
}

bool _looksLikeForeignScheme(String text) {
  final match = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*):').firstMatch(text);
  if (match == null) return false;
  final scheme = match.group(1)!.toLowerCase();
  if (scheme == 'http' || scheme == 'https') return false;
  final rest = text.substring(match.end);
  if (rest.startsWith('//')) return true;
  // `host:port` is a bare authority, not a scheme with a path.
  final authority = rest.split('/').first;
  return !RegExp(r'^\d{1,5}$').hasMatch(authority);
}

bool _looksLikeTailcatAddress(String text) {
  final pattern = RegExp(r'(?<![A-Za-z0-9_-])tc[A-Za-z0-9_=-]{14,}');
  return pattern.hasMatch(text);
}
