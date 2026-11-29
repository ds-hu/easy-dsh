// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/proot_command.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The PRoot argv/environment recipe is the whole Android local deployment;
/// these tests pin it without Android, since `build` is pure filesystem logic.
void main() {
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-dsh-proot-');
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  ({String nativeDir, String rootfs, String tmp}) fixture({bool bash = true}) {
    final nativeDir = Directory(p.join(temporary.path, 'native'))
      ..createSync(recursive: true);
    for (final name in ProotLibraries.all) {
      File(p.join(nativeDir.path, name)).writeAsStringSync('stub-$name');
    }
    final rootfs = Directory(p.join(temporary.path, 'rootfs'))
      ..createSync(recursive: true);
    if (bash) {
      final shell = File(p.join(rootfs.path, 'bin', 'bash'));
      shell.parent.createSync(recursive: true);
      shell.writeAsStringSync('#!/bin/sh\n');
    }
    final tmp = Directory(p.join(temporary.path, 'tmp'))..createSync();
    return (
      nativeDir: p.normalize(nativeDir.path),
      rootfs: p.normalize(rootfs.path),
      tmp: p.normalize(tmp.path),
    );
  }

  ProotLaunch build({
    bool bash = true,
    String guestCwd = '/workspace',
    String command = 'echo hello',
    Map<String, String> environment = const <String, String>{},
  }) {
    final paths = fixture(bash: bash);
    return ProotCommand.build(
      nativeLibraryDir: paths.nativeDir,
      rootfsDir: paths.rootfs,
      tmpDir: paths.tmp,
      guestCwd: guestCwd,
      command: command,
      environment: environment,
    );
  }

  group('guest argv', () {
    test('starts with the extracted PRoot binary and its fixed flags', () {
      final paths = fixture();
      final launch = ProotCommand.build(
        nativeLibraryDir: paths.nativeDir,
        rootfsDir: paths.rootfs,
        tmpDir: paths.tmp,
        guestCwd: '/workspace',
        command: 'echo hello',
      );
      expect(
        launch.argv.first,
        p.join(p.normalize(paths.nativeDir), 'libproot_exec.so'),
      );
      expect(launch.argv.sublist(1, 4), <String>[
        '--root-id',
        '--link2symlink',
        '--kill-on-exit',
      ]);
      expect(launch.argv, containsAllInOrder(<String>['-r', paths.rootfs]));
      expect(launch.argv, containsAllInOrder(<String>['-w', '/workspace']));
      expect(
        launch.argv,
        containsAllInOrder(<String>['-b', '/dev', '-b', '/proc', '-b', '/sys']),
      );
      expect(launch.argv, containsAllInOrder(<String>['/usr/bin/env', '-i']));
    });

    test('bash command is one eval snippet with positional arguments', () {
      final launch = build(command: 'apt-get update && apt-get install -y x');
      final envStart = launch.argv.indexOf('/usr/bin/env');
      expect(launch.argv.sublist(envStart + 2), <String>[
        'HOME=/root',
        'PATH=${ProotCommand.guestPath}',
        'LANG=C.UTF-8',
        '/bin/bash',
        '-lc',
        'cd -- "\$1" && eval "\$2"',
        'easy-dsh',
        '/workspace',
        'apt-get update && apt-get install -y x',
      ]);
    });

    test('falls back to /bin/sh when the image has no bash', () {
      final launch = build(bash: false);
      expect(launch.argv, contains('/bin/sh'));
      expect(launch.argv, isNot(contains('/bin/bash')));
    });

    test(
      'keeps the guest environment in a stable order and lets extras win',
      () {
        final launch = build(
          environment: const <String, String>{
            'PATH': '/custom/bin',
            'DEBIAN_FRONTEND': 'noninteractive',
          },
        );
        final envStart = launch.argv.indexOf('/usr/bin/env') + 2;
        expect(launch.argv.sublist(envStart, envStart + 4), <String>[
          'HOME=/root',
          'PATH=/custom/bin',
          'LANG=C.UTF-8',
          'DEBIAN_FRONTEND=noninteractive',
        ]);
      },
    );

    test('normalises a trailing slash in the guest cwd', () {
      final launch = build(guestCwd: '/workspace/');
      expect(launch.argv[launch.argv.indexOf('-w') + 1], '/workspace');
    });
  });

  group('process environment', () {
    test('points the loader at the native directory and talloc at tmp', () {
      final paths = fixture();
      final launch = ProotCommand.build(
        nativeLibraryDir: paths.nativeDir,
        rootfsDir: paths.rootfs,
        tmpDir: paths.tmp,
        guestCwd: '/workspace',
        command: 'true',
      );
      expect(launch.processEnvironment, <String, String>{
        'PROOT_LOADER': p.join(paths.nativeDir, 'libproot_loader.so'),
        'PROOT_TMP_DIR': paths.tmp,
        'TMPDIR': paths.tmp,
        'LD_LIBRARY_PATH': '${paths.tmp}:${paths.nativeDir}',
      });
      expect(launch.workingDirectory, p.dirname(paths.rootfs));
    });
  });

  group('validation', () {
    test('refuses relative host directories', () {
      expect(
        () => ProotCommand.build(
          nativeLibraryDir: 'native',
          rootfsDir: '/rootfs',
          tmpDir: '/tmp',
          guestCwd: '/workspace',
          command: 'true',
        ),
        throwsArgumentError,
      );
      expect(
        () => ProotCommand.build(
          nativeLibraryDir: '/native',
          rootfsDir: 'rootfs',
          tmpDir: '/tmp',
          guestCwd: '/workspace',
          command: 'true',
        ),
        throwsArgumentError,
      );
      expect(
        () => ProotCommand.build(
          nativeLibraryDir: '/native',
          rootfsDir: '/rootfs',
          tmpDir: 'tmp',
          guestCwd: '/workspace',
          command: 'true',
        ),
        throwsArgumentError,
      );
    });

    test('refuses a guest cwd that is not an absolute, plain path', () {
      for (final guestCwd in <String>[
        'workspace',
        '',
        '/workspace/../etc',
        '/workspace\\bin',
        '/workspace\u0000',
      ]) {
        expect(
          () => ProotCommand.validateGuestCwd(guestCwd),
          throwsArgumentError,
          reason: guestCwd,
        );
      }
      expect(ProotCommand.validateGuestCwd('/workspace'), '/workspace');
      expect(ProotCommand.validateGuestCwd('/workspace/sub'), '/workspace/sub');
    });

    test('refuses an empty or NUL-carrying command', () {
      expect(() => build(command: '   '), throwsArgumentError);
      expect(() => build(command: 'echo \u0000'), throwsArgumentError);
    });

    test('refuses environment keys that are not shell identifiers', () {
      expect(
        () => build(environment: const <String, String>{'1BAD': 'x'}),
        throwsArgumentError,
      );
      expect(
        () => build(environment: const <String, String>{'A-B': 'x'}),
        throwsArgumentError,
      );
      expect(
        () => build(environment: const <String, String>{'A': '\u0000'}),
        throwsArgumentError,
      );
    });
  });

  group('stageTalloc', () {
    test('copies libtalloc.so to its SONAME under tmpDir', () async {
      final paths = fixture();
      expect(ProotCommand.stageTalloc(paths.nativeDir, paths.tmp), isTrue);
      final staged = File(p.join(paths.tmp, 'libtalloc.so.2'));
      expect(await staged.exists(), isTrue);
      expect(
        await staged.readAsString(),
        await File(p.join(paths.nativeDir, 'libtalloc.so')).readAsString(),
      );
    });

    test('creates the tmp directory and is idempotent', () async {
      final paths = fixture();
      final missingTmp = p.join(temporary.path, 'not-yet');
      expect(ProotCommand.stageTalloc(paths.nativeDir, missingTmp), isTrue);
      final staged = File(p.join(missingTmp, 'libtalloc.so.2'));
      expect(await staged.exists(), isTrue);
      final earlier = await staged.lastModified();
      expect(ProotCommand.stageTalloc(paths.nativeDir, missingTmp), isTrue);
      expect(await staged.lastModified(), earlier);
    });

    test('reports a missing talloc instead of throwing', () {
      final nativeDir = Directory(p.join(temporary.path, 'empty'))
        ..createSync(recursive: true);
      final tmp = Directory(p.join(temporary.path, 'tmp2'))..createSync();
      expect(ProotCommand.stageTalloc(nativeDir.path, tmp.path), isFalse);
      expect(File(p.join(tmp.path, 'libtalloc.so.2')).existsSync(), isFalse);
    });
  });
}
