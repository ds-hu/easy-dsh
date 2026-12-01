// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Thrown when a small metadata document cannot be read.
final class TextFetchException implements Exception {
  /// Creates the exception.
  const TextFetchException(this.uri, this.problem);

  /// The document that could not be read.
  final Uri uri;

  /// A short technical reason.
  final String problem;

  @override
  String toString() => 'TextFetchException($uri: $problem)';
}

/// Reads a small UTF-8 document (registry metadata, a release index) with a
/// timeout and a size cap. Used for update checks, never for installers — those
/// stream to disk through [downloadToFile].
Future<String> fetchText(
  Uri uri, {
  Duration timeout = const Duration(seconds: 20),
  int maximumBytes = 4 * 1024 * 1024,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json, text/*');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw TextFetchException(uri, 'HTTP ${response.statusCode}');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
      if (builder.length > maximumBytes) {
        throw TextFetchException(
          uri,
          'document is larger than $maximumBytes bytes',
        );
      }
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  } on TimeoutException {
    throw TextFetchException(uri, 'timed out after ${timeout.inSeconds}s');
  } on SocketException catch (error) {
    throw TextFetchException(uri, error.message);
  } on HttpException catch (error) {
    throw TextFetchException(uri, error.message);
  } finally {
    client.close(force: true);
  }
}

/// The app's default [TextFetcher]: one small document over HTTPS.
Future<String> fetchTextFromNetwork(Uri url) => fetchText(url);

/// Whether a local `dsh web` answers on [port].
///
/// Adoption turns "the port still answers like a tokenless Harness" into "the
/// server the app started is still running", so the predicate must be exact:
/// another program that happens to hold the port must not be adopted.
typedef LocalServerCheck = Future<bool> Function(int port);

/// The largest refusal page worth reading; the real one is a few hundred bytes.
const int _serverCheckBodyLimit = 64 * 1024;

/// The real [LocalServerCheck]: GET the tokenless origin on `127.0.0.1`.
///
/// A running `dsh web` refuses a stranger with `401` and the fixed
/// `dsh web authentication required` sentence; the launch URL's token is what
/// mints the browser's cookie. The whole exchange is bounded to two seconds
/// because adoption happens on the launch path and a stale record must not
/// delay the first frame. Every failure — a closed port, a timeout, another
/// program's page — is simply false.
Future<bool> localHarnessAnswers(int port) async {
  const timeout = Duration(seconds: 2);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    // The outer timeout bounds the whole exchange, not each step: a server
    // that accepts the connection and then stalls still costs one time limit.
    return await _readServerRefusal(client, port).timeout(timeout);
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// GETs the tokenless origin and tells whether it answers as a bare Harness.
Future<bool> _readServerRefusal(HttpClient client, int port) async {
  final request = await client.getUrl(Uri.parse('http://127.0.0.1:$port/'));
  final response = await request.close();
  if (response.statusCode != HttpStatus.unauthorized) {
    await response.drain<void>();
    return false;
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response) {
    builder.add(chunk);
    if (builder.length > _serverCheckBodyLimit) return false;
  }
  return utf8
      .decode(builder.takeBytes(), allowMalformed: true)
      .contains('dsh web authentication required');
}
