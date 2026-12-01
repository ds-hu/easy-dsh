// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/download.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('extracts a hard link relative to its own folder', () async {
    final temporary = await Directory.systemTemp.createTemp('easy-dsh-tar-');
    addTearDown(() async {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final source = Directory(p.join(temporary.path, 'source'));
    final nested = Directory(p.join(source.path, 'sub'));
    await nested.create(recursive: true);
    final original = File(p.join(source.path, 'payload.txt'));
    await original.writeAsString('hard-linked payload');
    final linked = File(p.join(nested.path, 'copy.txt'));
    final linkResult = await Process.run('ln', [original.path, linked.path]);
    expect(linkResult.exitCode, 0, reason: '${linkResult.stderr}');

    final archive = File(p.join(temporary.path, 'payload.tar.gz'));
    final tarResult = await Process.run('tar', [
      '-czf',
      archive.path,
      '-C',
      source.path,
      'payload.txt',
      'sub/copy.txt',
    ]);
    expect(tarResult.exitCode, 0, reason: '${tarResult.stderr}');

    final destination = Directory(p.join(temporary.path, 'out'));
    await extractTarGz(archive, destination);

    // Without resolving the target against the link's folder, `sub/copy.txt`
    // would point at `<destination>/../payload.txt` and the copy would be
    // silently missing.
    expect(
      await File(p.join(destination.path, 'payload.txt')).readAsString(),
      'hard-linked payload',
    );
    expect(
      await File(p.join(destination.path, 'sub', 'copy.txt')).readAsString(),
      'hard-linked payload',
    );
  }, skip: Platform.isWindows);
}
