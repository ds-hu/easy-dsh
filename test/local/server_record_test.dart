// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/local/server_record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LocalServerRecord', () {
    test('round-trips its port through JSON', () {
      const record = LocalServerRecord(port: 3080);
      expect(record.toJson(), <String, Object?>{'port': 3080});

      final decoded = LocalServerRecord.fromJson(record.toJson());
      expect(decoded?.port, 3080);
      expect(decoded?.uri, Uri.parse('http://127.0.0.1:3080'));
    });

    test('round-trips the process id', () {
      const record = LocalServerRecord(port: 3080, pid: 4242);
      expect(record.toJson(), <String, Object?>{'port': 3080, 'pid': 4242});
      expect(LocalServerRecord.fromJson(record.toJson())?.pid, 4242);
    });

    test('ignores fields a newer version may add', () {
      final decoded = LocalServerRecord.fromJson(<String, Object?>{
        'port': 4000,
        'pid': 1234,
      });
      expect(decoded?.port, 4000);
      expect(decoded?.pid, 1234);
    });

    test('treats anything but a valid port as a damaged record', () {
      for (final raw in <Object?>[
        null,
        3080,
        'port',
        <Object?>[],
        <String, Object?>{},
        <String, Object?>{'port': null},
        <String, Object?>{'port': '3080'},
        <String, Object?>{'port': 0},
        <String, Object?>{'port': -1},
        <String, Object?>{'port': 65536},
        <String, Object?>{'port': 3080.5},
      ]) {
        expect(
          LocalServerRecord.fromJson(raw),
          isNull,
          reason: 'decoded $raw as a record',
        );
      }
    });
  });

  group('FileLocalServerRecordStore', () {
    late Directory directory;
    late File file;
    late FileLocalServerRecordStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('local_server_record_');
      file = File('${directory.path}/local_server.json');
      store = FileLocalServerRecordStore(file);
    });

    tearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('reads a missing file as no record', () async {
      expect(await store.read(), isNull);
    });

    test('round-trips a written record', () async {
      await store.write(const LocalServerRecord(port: 4321));

      expect(await file.exists(), isTrue);
      expect((await store.read())?.port, 4321);
    });

    test('writing null clears the file', () async {
      await store.write(const LocalServerRecord(port: 4321));
      await store.write(null);

      expect(await file.exists(), isFalse);
      expect(await store.read(), isNull);
    });

    test('clearing an already missing record is harmless', () async {
      await store.write(null);
      expect(await file.exists(), isFalse);
    });

    test('reads damaged JSON as no record', () async {
      await file.writeAsString('{"port": 4321');
      expect(await store.read(), isNull);
    });

    test('reads a non-object document as no record', () async {
      await file.writeAsString(jsonEncode(<Object?>[4321]));
      expect(await store.read(), isNull);
    });

    test('reads a document with a bad port as no record', () async {
      await file.writeAsString(jsonEncode(<String, Object?>{'port': 'nope'}));
      expect(await store.read(), isNull);
    });

    test('keeps the port and ignores extra fields', () async {
      await file.writeAsString(
        jsonEncode(<String, Object?>{'port': 4567, 'updated': 'yesterday'}),
      );
      expect((await store.read())?.port, 4567);
    });
  });
}
