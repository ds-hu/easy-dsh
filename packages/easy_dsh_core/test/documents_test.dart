// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

/// `dsh web` resolves its first default workspace on Linux by running
/// `xdg-user-dir DOCUMENTS` and refuses a missing answer or `$HOME`. The
/// contract below is what both guest runtimes have to provide for that lookup
/// to answer a directory DSH accepts.
void main() {
  group('contract', () {
    test('names the package both guests install', () {
      expect(GuestDocuments.package, 'xdg-user-dirs');
    });

    test('resolves the Documents directory inside the home DSH rejects', () {
      expect(GuestDocuments.directory, '/root/Documents');
      expect(GuestDocuments.directory, isNot(SandboxPaths.home));
      expect(
        SandboxPaths.isWithin(SandboxPaths.home, GuestDocuments.directory),
        isTrue,
      );
      expect(GuestDocuments.configPath, '/root/.config/user-dirs.dirs');
    });

    test('the user-dirs file is the assignment xdg-user-dir reads', () {
      expect(GuestDocuments.config, 'XDG_DOCUMENTS_DIR="\$HOME/Documents"\n');
      // One line is the whole XDG user-dirs format DSH's lookup needs; the
      // value keeps the literal `$HOME` so it does not depend on the user.
      expect(GuestDocuments.config.split('\n'), hasLength(2));
      expect(GuestDocuments.config, endsWith('\n'));
    });

    test('the probe and query commands use the guest shell', () {
      expect(
        GuestDocuments.probeCommand,
        'command -v xdg-user-dir >/dev/null 2>&1',
      );
      expect(GuestDocuments.queryCommand, 'xdg-user-dir DOCUMENTS');
    });
  });

  group('writeCommandFor', () {
    test('creates both paths and writes the same file', () {
      final command = GuestDocuments.writeCommandFor();
      expect(command, contains("mkdir -p '/root/Documents' '/root/.config'"));
      expect(
        command,
        contains("printf '%s\\n' 'XDG_DOCUMENTS_DIR=\"\$HOME/Documents\"'"),
      );
      expect(command, contains("> '/root/.config/user-dirs.dirs'"));
    });

    test('runs in a POSIX shell and is idempotent', () async {
      final temporary = await Directory.systemTemp.createTemp(
        'easy-dsh-documents-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final home = '${temporary.path}/root';
      final command = GuestDocuments.writeCommandFor(home: home);

      for (var attempt = 0; attempt < 2; attempt++) {
        final result = await Process.run('/bin/sh', <String>['-c', command]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      expect(
        await File('$home/.config/user-dirs.dirs').readAsString(),
        GuestDocuments.config,
      );
      expect(await Directory('$home/Documents').exists(), isTrue);
    }, skip: Platform.isWindows ? 'no POSIX shell on Windows' : false);
  });

  group('writeInto', () {
    late Directory temporary;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('easy-dsh-documents-');
    });

    tearDown(() async {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test('creates the Documents directory and the user-dirs file', () async {
      final home = Directory('${temporary.path}/root');

      await GuestDocuments.writeInto(home);

      expect(await Directory('${home.path}/Documents').exists(), isTrue);
      expect(
        await File('${home.path}/.config/user-dirs.dirs').readAsString(),
        GuestDocuments.config,
      );
      // DSH creates the nested default-workspace path itself; provisioning it
      // here would move that ownership into the app.
      expect(
        await Directory('${home.path}/Documents/deepseek-harness').exists(),
        isFalse,
      );
    });

    test('repairs a stale user-dirs file', () async {
      final home = Directory('${temporary.path}/root');
      final configFile = File('${home.path}/.config/user-dirs.dirs');
      await configFile.parent.create(recursive: true);
      await configFile.writeAsString(
        'XDG_DOCUMENTS_DIR="\$HOME/old"\nXDG_DOWNLOAD_DIR="\$HOME/Downloads"\n',
      );

      await GuestDocuments.writeInto(home);

      expect(await configFile.readAsString(), GuestDocuments.config);
    });

    test('creates a guest home that does not exist yet', () async {
      final home = Directory('${temporary.path}/missing/root');

      await GuestDocuments.writeInto(home);

      expect(
        await File('${home.path}/.config/user-dirs.dirs').exists(),
        isTrue,
      );
      expect(await Directory('${home.path}/Documents').exists(), isTrue);
    });
  });
}
