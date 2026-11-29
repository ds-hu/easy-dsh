// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// Probes a direct origin with `dart:io`.
///
/// The answer is deliberately tolerant: any HTTP response means the server is
/// there, and the body is only read far enough to recognise DSH. A failure to
/// connect is turned into a [DirectProbeFailure] instead of an exception, so
/// the session can explain it.
final class IoDirectProbeTransport implements DirectProbeTransport {
  /// Creates the transport.
  const IoDirectProbeTransport();

  static const int _bodyLimit = 64 * 1024;

  @override
  Future<DirectProbeReply> get(Uri url, {required Duration timeout}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    final watch = Stopwatch()..start();
    try {
      final request = await client.getUrl(url).timeout(timeout);
      request
        ..followRedirects = false
        ..headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/json;q=0.9,*/*;q=0.8',
        );
      final response = await request.close().timeout(timeout);
      final body = await _readBody(response).timeout(timeout);
      watch.stop();
      return DirectProbeReply(
        statusCode: response.statusCode,
        body: body,
        latency: watch.elapsed,
        failure: null,
      );
    } on TimeoutException {
      return _failure(DirectProbeFailure.timeout, watch, 'timed out');
    } on HandshakeException catch (error) {
      return _failure(DirectProbeFailure.tlsRejected, watch, error.message);
    } on TlsException catch (error) {
      return _failure(DirectProbeFailure.tlsRejected, watch, error.message);
    } on SocketException catch (error) {
      return _failure(DirectProbeFailure.unreachable, watch, error.message);
    } on HttpException catch (error) {
      return _failure(DirectProbeFailure.notHttp, watch, error.message);
    } on Object catch (error) {
      return _failure(DirectProbeFailure.unknown, watch, error.toString());
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _readBody(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length >= _bodyLimit) break;
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  DirectProbeReply _failure(
    DirectProbeFailure failure,
    Stopwatch watch,
    String detail,
  ) {
    watch.stop();
    return DirectProbeReply(
      statusCode: null,
      body: '',
      latency: watch.elapsed,
      failure: failure,
      detail: detail,
    );
  }
}
