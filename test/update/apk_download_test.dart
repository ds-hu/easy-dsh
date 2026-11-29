// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/update/apk_download.dart';
import 'package:easy_dsh/src/update/github_release.dart';
import 'package:easy_dsh/src/update/update_selection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/update.dart';

void main() {
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy_dsh_update_');
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  test('downloads an asset atomically and reports progress', () async {
    final body = List<int>.generate(64, (index) => index);
    final (server, served) = await _serveOnce(body);
    final destination = File('${temporary.path}/updates/$arm64Asset');
    final progress = <int>[];
    await downloadApk(
      _asset(_serverUri(server, arm64Asset), size: body.length),
      destination,
      onProgress: (received, total) {
        progress.add(received);
        expect(total, body.length);
      },
    );
    await served;
    expect(await destination.readAsBytes(), body);
    expect(progress, isNotEmpty);
    expect(progress.last, body.length);
    expect(await File('${destination.path}.part').exists(), isFalse);
  });

  test('rejects a non-200 response and leaves no partial file', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final served = server.first.then((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    final destination = File('${temporary.path}/updates/$arm64Asset');
    await expectLater(
      downloadApk(_asset(_serverUri(server, arm64Asset), size: 8), destination),
      throwsA(isA<HttpException>()),
    );
    await served;
    expect(await destination.exists(), isFalse);
    expect(await File('${destination.path}.part').exists(), isFalse);
  });

  test('prepareUpdateApk reuses a complete file without downloading', () async {
    final candidate = _candidate(
      Uri.parse('http://127.0.0.1:1/never-fetched.apk'),
      size: 8,
    );
    final cached = File('${temporary.path}/${candidate.fileName}');
    await temporary.create(recursive: true);
    await cached.writeAsBytes(const [1, 2, 3, 4, 5, 6, 7, 8]);
    final progress = <int>[];
    final file = await prepareUpdateApk(
      candidate,
      onProgress: (received, total) => progress.add(received),
      cacheDirectory: () async => temporary,
    );
    // The joined path may use a different separator than the one above on
    // Windows; the file behind it is what matters.
    expect(file.path.endsWith(candidate.fileName), isTrue);
    expect(await cached.readAsBytes(), const [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(await file.exists(), isTrue);
    expect(progress.single, 8);
  });

  test('prepareUpdateApk rejects a short download and deletes it', () async {
    final body = const [7, 7, 7];
    final (server, served) = await _serveOnce(body);
    final candidate = _candidate(_serverUri(server, arm64Asset), size: 64);
    await expectLater(
      prepareUpdateApk(
        candidate,
        onProgress: (received, total) {},
        cacheDirectory: () async => temporary,
      ),
      throwsA(isA<StateError>()),
    );
    await served;
    final destination = File('${temporary.path}/${candidate.fileName}');
    expect(await destination.exists(), isFalse);
  });
}

ReleaseAsset _asset(Uri url, {required int size}) =>
    ReleaseAsset(name: arm64Asset, downloadUrl: url, size: size);

UpdateCandidate _candidate(Uri url, {required int size}) {
  final release = parseLatestRelease(updateReleaseDocument(assetSize: size));
  return UpdateCandidate(
    release: release,
    asset: _asset(url, size: size),
    arch: 'arm64',
  );
}

/// The loopback URI for [path] on [server]; `HttpServer` does not expose one.
Uri _serverUri(HttpServer server, String path) => Uri(
  scheme: 'http',
  host: InternetAddress.loopbackIPv4.address,
  port: server.port,
  path: path,
);

Future<(HttpServer, Future<void>)> _serveOnce(List<int> body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final served = server.first.then((request) async {
    request.response.headers.contentLength = body.length;
    request.response.add(body);
    await request.response.close();
  });
  return (server, served);
}
