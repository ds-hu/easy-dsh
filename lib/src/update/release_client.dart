// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Reads one small release document. Injected so tests never touch the network.
typedef ReleaseFetcher = Future<String> Function(Uri url);

/// The largest release document the app will read; the real one is a few KB.
const int _maximumDocumentBytes = 2 * 1024 * 1024;

/// Fetches [url] for the update check.
///
/// GitHub's API requires the `Accept` variant and a `User-Agent`; the document
/// is capped at two megabytes and the whole exchange times out after twenty
/// seconds. The response body is only ever parsed, never logged.
Future<String> fetchReleaseDocument(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  const timeout = Duration(seconds: 20);
  try {
    final request = await client.getUrl(url).timeout(timeout);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    request.headers.set(HttpHeaders.userAgentHeader, 'easy-dsh');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
      if (builder.length > _maximumDocumentBytes) {
        throw HttpException('the release document is too large', uri: url);
      }
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  } on TimeoutException {
    throw HttpException('the update check timed out', uri: url);
  } finally {
    client.close(force: true);
  }
}
