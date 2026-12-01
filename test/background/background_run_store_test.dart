// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/background/background_run_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late File file;
  late FileBackgroundRunStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('easy_dsh_background');
    file = File(p.join(directory.path, 'background_run.json'));
    store = FileBackgroundRunStore(file);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('round-trips the opt-in both ways', () async {
    expect(await store.readEnabled(), isFalse);

    await store.writeEnabled(true);
    expect(await store.readEnabled(), isTrue);

    await store.writeEnabled(false);
    expect(await store.readEnabled(), isFalse);
  });

  test('a missing file means the opt-in is off', () async {
    expect(await file.exists(), isFalse);

    expect(await store.readEnabled(), isFalse);
  });

  test('a damaged file means the opt-in is off', () async {
    await file.writeAsString('not json');

    expect(await store.readEnabled(), isFalse);
  });

  test('a non-boolean value means the opt-in is off', () async {
    await file.writeAsString('{"enabled": "yes"}');

    expect(await store.readEnabled(), isFalse);
  });
}
