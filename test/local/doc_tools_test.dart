// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/doc_tools.dart';
import 'package:easy_dsh/src/local/host_process.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The document tools are an optional npm package, so what matters here is
/// its identity — the name npm installs and the directory a runtime looks for
/// — not the install itself, which needs a network and a device.
void main() {
  late Directory temporary;
  late Directory nodeModules;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-dsh-doc-tools-');
    nodeModules = Directory(p.join(temporary.path, 'node_modules'));
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  group('hasDocTools', () {
    test('answers false on an empty tree', () async {
      await nodeModules.create(recursive: true);
      expect(await hasDocTools(nodeModules), isFalse);
    });

    test('finds the package where npm puts it', () async {
      Directory(
        p.join(nodeModules.path, '@deepseek-ai', 'libreoffice-kit-wasm'),
      ).createSync(recursive: true);
      expect(await hasDocTools(nodeModules), isTrue);
    });

    test('is not fooled by another @deepseek-ai package', () async {
      Directory(p.join(nodeModules.path, '@deepseek-ai', 'dsh'))
          .createSync(recursive: true);
      expect(await hasDocTools(nodeModules), isFalse);
    });
  });

  test('the install spec asks for the latest document tools', () {
    expect(docToolsPackage, '@deepseek-ai/libreoffice-kit-wasm');
    expect(docToolsSpec, '@deepseek-ai/libreoffice-kit-wasm@latest');
    expect(npmInstallArguments(prefix: '/p', package: docToolsSpec), <String>[
      'install',
      '-g',
      '@deepseek-ai/libreoffice-kit-wasm@latest',
      '--prefix',
      '/p',
    ]);
  });
}
