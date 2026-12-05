// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/downloads/download_sink.dart';
import 'package:easy_dsh/src/downloads/platform_download_sink.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late File source;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('easy_dsh_android_sink_test');
    source = File(p.join(root.path, 'download-0.part'));
    await source.writeAsString('bytes');
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(AndroidDownloadSink.channel, null);
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('hands the temporary file and the final name to the channel', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(AndroidDownloadSink.channel, (
      call,
    ) async {
      calls.add(call);
      return {'place': 'downloads', 'name': 'report (1).txt'};
    });

    final saved = await const AndroidDownloadSink().save(
      name: 'report.txt',
      mimeType: 'text/plain',
      source: source,
    );

    expect(calls.single.method, 'save');
    expect(calls.single.arguments, {
      'path': source.path,
      'name': 'report.txt',
      'mimeType': 'text/plain',
    });
    expect(saved.name, 'report (1).txt');
    expect(saved.place, DownloadPlace.downloads);
  });

  test('keeps the app-storage answer for Android 9 and older', () async {
    messenger.setMockMethodCallHandler(AndroidDownloadSink.channel, (
      call,
    ) async {
      return {'place': 'appStorage', 'name': 'report.txt'};
    });

    final saved = await const AndroidDownloadSink().save(
      name: 'report.txt',
      mimeType: 'text/plain',
      source: source,
    );

    expect(saved.place, DownloadPlace.appStorage);
  });

  test('a native failure becomes a DownloadSaveException', () async {
    messenger.setMockMethodCallHandler(AndroidDownloadSink.channel, (
      call,
    ) async {
      throw PlatformException(code: 'failed', message: 'no space');
    });

    await expectLater(
      const AndroidDownloadSink().save(
        name: 'report.txt',
        mimeType: 'text/plain',
        source: source,
      ),
      throwsA(isA<DownloadSaveException>()),
    );
  });
}
