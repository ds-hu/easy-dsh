// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/downloads/download_sink.dart';
import 'package:easy_dsh/src/downloads/harness_downloads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late _RecordingSink sink;
  late HarnessDownloadController controller;
  late List<DownloadOutcome> outcomes;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('easy_dsh_downloads_test');
    sink = _RecordingSink();
    controller = HarnessDownloadController(
      sink: sink,
      temporaryDirectory: () async => root,
    );
    outcomes = [];
    controller.outcomes.listen(outcomes.add);
  });

  tearDown(() async {
    await controller.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Map<String, Object?>> send(Map<String, Object?> message) =>
      controller.handle([jsonEncode(message)]);

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('assembles the chunks into one saved file', () async {
    expect(await send({'t': 'begin', 'id': 'a', 'name': '报告.pdf'}), {
      'ok': true,
    });
    expect(await send({'t': 'meta', 'id': 'a', 'type': 'application/pdf'}), {
      'ok': true,
    });
    expect(
      await send({
        't': 'chunk',
        'id': 'a',
        'data': base64Encode([1, 2, 3]),
      }),
      {'ok': true},
    );
    expect(
      await send({
        't': 'chunk',
        'id': 'a',
        'data': base64Encode([4, 5]),
      }),
      {'ok': true},
    );
    expect(await send({'t': 'end', 'id': 'a'}), {'ok': true});
    await settle();

    expect(sink.saves, hasLength(1));
    expect(sink.saves.single.name, '报告.pdf');
    expect(sink.saves.single.mimeType, 'application/pdf');
    expect(sink.saves.single.bytes, [1, 2, 3, 4, 5]);
    expect(outcomes, hasLength(1));
    expect(
      (outcomes.single as DownloadSaved).saved.name,
      '报告.pdf',
      reason: 'the outcome carries the saved file, not just the page name',
    );
    expect(
      await Directory(p.join(root.path, 'harness-downloads')).list().toList(),
      isEmpty,
      reason: 'the temporary file is deleted once the sink took it',
    );
  });

  test('two transfers in flight do not mix their bytes', () async {
    await send({'t': 'begin', 'id': 'a', 'name': 'a.txt'});
    await send({'t': 'begin', 'id': 'b', 'name': 'b.txt'});
    await send({
      't': 'chunk',
      'id': 'a',
      'data': base64Encode([1]),
    });
    await send({
      't': 'chunk',
      'id': 'b',
      'data': base64Encode([2]),
    });
    await send({
      't': 'chunk',
      'id': 'a',
      'data': base64Encode([3]),
    });
    await send({'t': 'end', 'id': 'a'});
    await send({'t': 'end', 'id': 'b'});
    await settle();

    final saved = {for (final save in sink.saves) save.name: save.bytes};
    expect(saved['a.txt'], [1, 3]);
    expect(saved['b.txt'], [2]);
  });

  test('a transfer the page gives up on reports once and leaves no file', () async {
    await send({'t': 'begin', 'id': 'a', 'name': 'a.txt'});
    await send({
      't': 'chunk',
      'id': 'a',
      'data': base64Encode([1]),
    });
    await send({'t': 'fail', 'id': 'a'});
    // The page's catch may send a second fail; the first one already reported.
    await send({'t': 'fail', 'id': 'a'});
    await settle();

    expect(sink.saves, isEmpty);
    expect(outcomes, hasLength(1));
    expect((outcomes.single as DownloadFailed).name, 'a.txt');
    expect(
      await Directory(p.join(root.path, 'harness-downloads')).list().toList(),
      isEmpty,
    );
  });

  test('an unsafe page name becomes one safe file name', () async {
    await send({'t': 'begin', 'id': 'a', 'name': '../../etc/target.txt'});
    await send({
      't': 'chunk',
      'id': 'a',
      'data': base64Encode([1]),
    });
    await send({'t': 'end', 'id': 'a'});
    await settle();

    expect(sink.saves.single.name, 'target.txt');
  });

  test('a sink failure becomes a failed outcome, not a crash', () async {
    sink.fail = true;
    await send({'t': 'begin', 'id': 'a', 'name': 'a.txt'});
    await send({
      't': 'chunk',
      'id': 'a',
      'data': base64Encode([1]),
    });
    expect(await send({'t': 'end', 'id': 'a'}), {'ok': false});
    await settle();

    expect(outcomes.single, isA<DownloadFailed>());
    expect(
      await Directory(p.join(root.path, 'harness-downloads')).list().toList(),
      isEmpty,
      reason: 'a file the sink rejected is not left in the cache',
    );
  });

  test('a malformed message is rejected without touching a transfer', () async {
    expect(await controller.handle([]), {'ok': false});
    expect(await controller.handle(['not json']), {'ok': false});
    expect(await controller.handle([42]), {'ok': false});
    expect(
      await controller.handle([
        jsonEncode({'t': 'nope', 'id': 'a'}),
      ]),
      {'ok': false},
    );
    expect(
      await controller.handle([
        jsonEncode({'t': 'chunk', 'id': 'a'}),
      ]),
      {'ok': false},
    );
    expect(outcomes, isEmpty);
  });

  test('a bad base64 chunk stops the transfer and reports it', () async {
    await send({'t': 'begin', 'id': 'a', 'name': 'a.txt'});
    expect(await send({'t': 'chunk', 'id': 'a', 'data': 'not base64!'}), {
      'ok': false,
    });
    expect(await send({'t': 'end', 'id': 'a'}), {'ok': false});
    await settle();

    expect(outcomes.single, isA<DownloadFailed>());
    expect(sink.saves, isEmpty);
  });

  test('an empty transfer still saves an empty file', () async {
    await send({'t': 'begin', 'id': 'a', 'name': 'empty.txt'});
    expect(await send({'t': 'end', 'id': 'a'}), {'ok': true});
    await settle();

    expect(sink.saves.single.bytes, isEmpty);
  });
}

final class _RecordingSink implements DownloadSink {
  final List<({String name, String mimeType, List<int> bytes})> saves = [];
  bool fail = false;

  @override
  Future<SavedDownload> save({
    required String name,
    required String mimeType,
    required File source,
  }) async {
    if (fail) throw const DownloadSaveException('no room');
    saves.add((
      name: name,
      mimeType: mimeType,
      bytes: await source.readAsBytes(),
    ));
    return SavedDownload(name: name, place: DownloadPlace.downloads);
  }
}
