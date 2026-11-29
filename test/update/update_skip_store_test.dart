// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/storage/update_skip_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late FileUpdateSkipStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('easy_dsh_update');
    store = FileUpdateSkipStore(File(p.join(directory.path, 'update.json')));
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('round-trips the skipped release and clears it', () async {
    expect(await store.read(), isNull);

    await store.write('v0.3.0');
    expect(await store.read(), 'v0.3.0');

    await store.write(null);
    expect(await store.read(), isNull);
  });

  test('a damaged file means no release is skipped', () async {
    await File(p.join(directory.path, 'update.json')).writeAsString('not json');

    expect(await store.read(), isNull);
  });

  test('an empty value means no release is skipped', () async {
    await File(p.join(directory.path, 'update.json'))
        .writeAsString('{"skippedVersion": ""}');

    expect(await store.read(), isNull);
  });
}
