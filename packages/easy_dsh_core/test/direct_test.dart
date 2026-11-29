// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

const String _tailcatAddress =
    'tc4f0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7';

DirectProbeReply _reply({
  int? statusCode,
  String body = '',
  Duration latency = const Duration(milliseconds: 12),
  DirectProbeFailure? failure,
  String? detail,
}) => DirectProbeReply(
  statusCode: statusCode,
  body: body,
  latency: latency,
  failure: failure,
  detail: detail,
);

void _expectProblem(String input, DirectProblem problem) {
  expect(
    () => parseDirectAddress(input),
    throwsA(
      isA<DirectAddressException>().having(
        (error) => error.problem,
        'problem',
        problem,
      ),
    ),
  );
}

final class _RecordingTransport implements DirectProbeTransport {
  _RecordingTransport(this.respond);

  final Future<DirectProbeReply> Function(Uri url, Duration timeout) respond;
  Uri? requested;
  Duration? requestedTimeout;

  @override
  Future<DirectProbeReply> get(Uri url, {required Duration timeout}) {
    requested = url;
    requestedTimeout = timeout;
    return respond(url, timeout);
  }
}

void main() {
  group('parseDirectAddress', () {
    test('reads a printed URL without a token', () {
      final parsed = parseDirectAddress('https://app.example/');
      expect(parsed.origin, Uri.parse('https://app.example'));
      expect(parsed.token, isNull);
      expect(parsed.launchUri, isNull);
    });

    test('reads the printed URL and extracts the launch token', () {
      final parsed = parseDirectAddress(
        'http://192.168.1.5:3080/?token=abc123',
      );
      expect(parsed.origin, Uri.parse('http://192.168.1.5:3080'));
      expect(parsed.token, 'abc123');
      expect(
        parsed.launchUri,
        Uri.parse('http://192.168.1.5:3080/?token=abc123'),
      );
    });

    test('keeps a reverse-proxy path prefix with its trailing slash', () {
      final parsed = parseDirectAddress(
        'https://app.example/ui/?token=secret-token',
      );
      expect(parsed.origin, Uri.parse('https://app.example/ui/'));
      expect(parsed.origin.path, '/ui/');
      expect(parsed.token, 'secret-token');
      expect(
        parsed.launchUri,
        Uri.parse('https://app.example/ui/?token=secret-token'),
      );
      expect(directDisplay(parsed.origin), 'app.example/ui');
    });

    test('adds a trailing slash to a path prefix that lacks one', () {
      final parsed = parseDirectAddress('http://app.example/ui');
      expect(parsed.origin.path, '/ui/');
    });

    test('finds the URL inside pasted text', () {
      final parsed = parseDirectAddress(
        'dsh web printed http://192.168.1.5:3080/?token=tok-1234 - open it',
      );
      expect(parsed.origin, Uri.parse('http://192.168.1.5:3080'));
      expect(parsed.token, 'tok-1234');
    });

    test('does not swallow the punctuation after a pasted URL', () {
      final parsed = parseDirectAddress(
        'Open http://192.168.1.5:3080/?token=abc123.',
      );
      expect(parsed.token, 'abc123');
    });

    test('decodes the token from the query string', () {
      final parsed = parseDirectAddress('http://host:3080/?token=a%2Bb');
      expect(parsed.token, 'a+b');
      expect(parsed.launchUri?.queryParameters['token'], 'a+b');
    });

    test('keeps other query parameters on the launch URI only', () {
      final parsed = parseDirectAddress('http://host:3080/?foo=1&token=abc123');
      expect(parsed.origin.query, isEmpty);
      expect(parsed.launchUri?.queryParameters, {
        'foo': '1',
        'token': 'abc123',
      });
    });

    test('defaults a bare host:port to http', () {
      final parsed = parseDirectAddress('192.168.1.5:3080');
      expect(parsed.origin, Uri.parse('http://192.168.1.5:3080'));
      expect(parsed.token, isNull);
      expect(directAuthority(parsed.origin), '192.168.1.5:3080');
    });

    test('accepts a bare host without a port', () {
      expect(
        parseDirectAddress('localhost').origin,
        Uri.parse('http://localhost'),
      );
    });

    test('accepts a bare host with a path prefix', () {
      final parsed = parseDirectAddress('app.example/ui/');
      expect(parsed.origin, Uri.parse('http://app.example/ui/'));
      expect(directDisplay(parsed.origin), 'app.example/ui');
    });

    test('accepts IPv6 literals', () {
      final parsed = parseDirectAddress('[::1]:3080');
      expect(parsed.origin.host, '::1');
      expect(parsed.origin.toString(), 'http://[::1]:3080');
      expect(directAuthority(parsed.origin), '[::1]:3080');
      expect(directDisplay(parsed.origin), '[::1]:3080');
    });

    test('accepts an IPv6 literal without a port', () {
      final parsed = parseDirectAddress('[::1]');
      expect(parsed.origin.toString(), 'http://[::1]');
    });

    test('omits the default port of the scheme', () {
      final parsed = parseDirectAddress('https://app.example:443/');
      expect(parsed.origin.toString(), 'https://app.example');
      expect(directAuthority(parsed.origin), 'app.example');
    });

    test('ignores a fragment and userinfo', () {
      final parsed = parseDirectAddress('http://user:pass@host:3080/#top');
      expect(parsed.origin, Uri.parse('http://host:3080'));
      expect(parsed.origin.userInfo, isEmpty);
      expect(parsed.origin.hasFragment, isFalse);
    });

    test('rejects empty input', () {
      _expectProblem('   ', DirectProblem.empty);
    });

    test('rejects a tailcat address as a plugin address', () {
      _expectProblem(_tailcatAddress, DirectProblem.notAnAddress);
      _expectProblem(
        'tailcat forward $_tailcatAddress 18080:13080',
        DirectProblem.notAnAddress,
      );
    });

    test('rejects other schemes', () {
      _expectProblem('ftp://example.com/file', DirectProblem.unsupportedScheme);
      _expectProblem('file:///tmp/socket', DirectProblem.unsupportedScheme);
    });

    test('rejects a URL without a host', () {
      _expectProblem('http:///path', DirectProblem.missingHost);
    });

    test('rejects an unusable port', () {
      _expectProblem('http://host:99999/', DirectProblem.badAddress);
      _expectProblem('http://host:abc/', DirectProblem.badAddress);
    });

    test('rejects prose that contains no address', () {
      _expectProblem('the server is on my desk', DirectProblem.notAnAddress);
      _expectProblem('hello!', DirectProblem.notAnAddress);
    });
  });

  group('display helpers', () {
    test('masks tokens to two and four characters', () {
      expect(maskedToken('abcdefgh'), 'ab…efgh');
      expect(maskedToken('0123456789'), '01…6789');
    });

    test('masks short tokens completely', () {
      expect(maskedToken('short'), '…');
      expect(maskedToken(''), '…');
    });

    test('formats the authority with brackets for IPv6', () {
      expect(
        directAuthority(Uri.parse('http://192.168.1.5:3080')),
        '192.168.1.5:3080',
      );
      expect(directAuthority(Uri.parse('https://[::1]:3080')), '[::1]:3080');
    });

    test('formats the display with the path prefix', () {
      expect(directDisplay(Uri.parse('https://app.example/')), 'app.example');
      expect(
        directDisplay(Uri.parse('https://app.example/ui/')),
        'app.example/ui',
      );
    });

    test('never prints the token', () {
      final parsed = parseDirectAddress('http://host:3080/?token=abc123');
      expect(parsed.toString(), isNot(contains('abc123')));
    });
  });

  group('DirectProbe', () {
    test('treats a 401 authentication challenge as a Harness', () async {
      final transport = _RecordingTransport(
        (url, timeout) async => _reply(
          statusCode: 401,
          body: 'DSH Web Authentication Required',
          latency: const Duration(milliseconds: 9),
        ),
      );
      final result = await DirectProbe(transport: transport)
          .check(parseDirectAddress('http://192.168.1.5:3080'));

      expect(result.reachable, isTrue);
      expect(result.isHarness, isTrue);
      expect(result.statusCode, 401);
      expect(result.failure, isNull);
      expect(result.latency, const Duration(milliseconds: 9));
      expect(transport.requested, Uri.parse('http://192.168.1.5:3080'));
    });

    test('recognises the brand in a 200 page', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) async =>
              _reply(statusCode: 200, body: '<title>DeepSeek Harness</title>'),
        ),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isTrue);
      expect(result.isHarness, isTrue);
    });

    test('treats a plain answer as reachable but not a Harness', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) async => _reply(statusCode: 200, body: 'hello'),
        ),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isTrue);
      expect(result.isHarness, isFalse);
    });

    test('treats a 5xx as reachable but not a Harness', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) async => _reply(statusCode: 503, body: 'down'),
        ),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isTrue);
      expect(result.isHarness, isFalse);
      expect(result.statusCode, 503);
    });

    test('recognises the Harness behind a failing proxy page', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) async =>
              _reply(statusCode: 502, body: 'dsh web is restarting'),
        ),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isTrue);
      expect(result.isHarness, isTrue);
    });

    test('maps a transport failure and keeps its detail', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) async => _reply(
            failure: DirectProbeFailure.tlsRejected,
            detail: 'certificate expired',
          ),
        ),
      ).check(parseDirectAddress('https://host:3080'));

      expect(result.reachable, isFalse);
      expect(result.isHarness, isFalse);
      expect(result.failure, DirectProbeFailure.tlsRejected);
      expect(result.detail, 'certificate expired');
    });

    test('a reply without a status or failure is unknown', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport((url, timeout) async => _reply()),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isFalse);
      expect(result.failure, DirectProbeFailure.unknown);
    });

    test('defaults to a five-second timeout', () async {
      final transport = _RecordingTransport(
        (url, timeout) async => _reply(statusCode: 200),
      );
      final probe = DirectProbe(transport: transport);
      await probe.check(parseDirectAddress('http://host:3080'));

      expect(probe.timeout, const Duration(seconds: 5));
      expect(transport.requestedTimeout, const Duration(seconds: 5));
    });

    test('honours a custom timeout', () async {
      final transport = _RecordingTransport(
        (url, timeout) async => _reply(statusCode: 200),
      );
      await DirectProbe(
        transport: transport,
        timeout: const Duration(seconds: 2),
      ).check(parseDirectAddress('http://host:3080'));

      expect(transport.requestedTimeout, const Duration(seconds: 2));
    });

    test('a slow transport becomes a timeout', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) => Completer<DirectProbeReply>().future,
        ),
        timeout: const Duration(milliseconds: 10),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isFalse);
      expect(result.failure, DirectProbeFailure.timeout);
      expect(result.detail, contains('10 ms'));
    });

    test('a throwing transport becomes unknown with the message', () async {
      final result = await DirectProbe(
        transport: _RecordingTransport(
          (url, timeout) => throw Exception('socket closed'),
        ),
      ).check(parseDirectAddress('http://host:3080'));

      expect(result.reachable, isFalse);
      expect(result.failure, DirectProbeFailure.unknown);
      expect(result.detail, contains('socket closed'));
    });

    test('probe failure codes are stable', () {
      expect(DirectProbeFailure.values.map((failure) => failure.code), [
        'unreachable',
        'timeout',
        'tls_rejected',
        'not_http',
        'unknown',
      ]);
    });
  });
}
