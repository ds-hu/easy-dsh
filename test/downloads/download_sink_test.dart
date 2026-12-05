// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/downloads/download_sink.dart';
import 'package:easy_dsh/src/downloads/platform_download_sink.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('safeDownloadName', () {
    test('keeps only the last path component', () {
      expect(safeDownloadName('../../etc/passwd'), 'passwd');
      expect(safeDownloadName(r'C:\Users\me\report.pdf'), 'report.pdf');
      expect(safeDownloadName('a/b\\c.txt'), 'c.txt');
    });

    test('repairs characters the platform refuses', () {
      expect(safeDownloadName('a:b?.txt'), 'a_b_.txt');
      expect(safeDownloadName('  spaced.txt  '), 'spaced.txt');
      expect(safeDownloadName('....'), 'download');
      expect(safeDownloadName(''), 'download');
      expect(safeDownloadName('   '), 'download');
    });

    test('escapes Windows device names', () {
      expect(safeDownloadName('CON'), '_CON');
      expect(safeDownloadName('con.txt'), '_con.txt');
      expect(safeDownloadName('console.txt'), 'console.txt');
    });

    test('caps the UTF-8 length without splitting a character or suffix', () {
      final name = safeDownloadName('${List.filled(300, '文').join()}.txt');
      expect(name.endsWith('.txt'), isTrue);
      expect(utf8.encode(name).length, lessThanOrEqualTo(200));
      // The clamped name is still valid UTF-8: no replacement characters or
      // a half character.
      expect(utf8.decode(utf8.encode(name)), name);
    });
  });

  group('safeMimeType', () {
    test('strips parameters and lowercases', () {
      expect(safeMimeType('Text/Plain; charset=utf-8'), 'text/plain');
    });

    test('falls back for a missing or malformed type', () {
      expect(safeMimeType(null), 'application/octet-stream');
      expect(safeMimeType(''), 'application/octet-stream');
      expect(safeMimeType('not a mime'), 'application/octet-stream');
    });
  });

  group('FileDownloadSink', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('easy_dsh_sink_test');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    Future<File> source(String name, String contents) async {
      final file = File(p.join(root.path, 'source-$name'));
      await file.writeAsString(contents);
      return file;
    }

    test('copies the file and reports the folder', () async {
      final destination = Directory(p.join(root.path, 'downloads'));
      final sink = FileDownloadSink(
        place: DownloadPlace.downloads,
        directory: destination,
      );
      final saved = await sink.save(
        name: 'report.txt',
        mimeType: 'text/plain',
        source: await source('one', 'hello'),
      );

      expect(saved.name, 'report.txt');
      expect(saved.place, DownloadPlace.downloads);
      expect(
        await File(p.join(destination.path, 'report.txt')).readAsString(),
        'hello',
      );
    });

    test('renames a name that is already taken', () async {
      final destination = Directory(p.join(root.path, 'downloads'));
      final sink = FileDownloadSink(
        place: DownloadPlace.downloads,
        directory: destination,
      );
      final first = await sink.save(
        name: 'report.txt',
        mimeType: 'text/plain',
        source: await source('one', 'first'),
      );
      final second = await sink.save(
        name: 'report.txt',
        mimeType: 'text/plain',
        source: await source('two', 'second'),
      );

      expect(first.name, 'report.txt');
      expect(second.name, 'report (1).txt');
      expect(
        await File(p.join(destination.path, 'report (1).txt')).readAsString(),
        'second',
      );
    });

    test('saves into the app documents place for iOS', () async {
      final destination = Directory(p.join(root.path, 'documents'));
      final sink = FileDownloadSink(
        place: DownloadPlace.appDocuments,
        directory: destination,
      );
      final saved = await sink.save(
        name: 'note.md',
        mimeType: 'text/markdown',
        source: await source('note', '# note'),
      );

      expect(saved.place, DownloadPlace.appDocuments);
      expect(await File(p.join(destination.path, 'note.md')).exists(), isTrue);
    });

    test('cleans a path that slipped through to the sink', () async {
      final destination = Directory(p.join(root.path, 'downloads'));
      final sink = FileDownloadSink(
        place: DownloadPlace.downloads,
        directory: destination,
      );
      final saved = await sink.save(
        name: '../../escape.txt',
        mimeType: 'text/plain',
        source: await source('escape', 'still here'),
      );

      expect(saved.name, 'escape.txt');
      expect(
        await File(p.join(destination.path, 'escape.txt')).exists(),
        isTrue,
      );
      expect(await File(p.join(root.path, 'escape.txt')).exists(), isFalse);
    });
  });
}
