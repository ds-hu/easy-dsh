// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/guest_libraries.dart';
import 'package:easy_dsh/src/local/ubuntu_release.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart' show GuestDocuments;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The Node.js tarball links `libatomic.so.1`, which `ubuntu-base` does not
/// ship; the base package step and its repair check are what keep the guest
/// from failing the version probe with an empty stdout. The same list also
/// carries the XDG Documents tool `dsh web` needs for its first workspace.
void main() {
  late Directory temporary;
  late Directory rootfs;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-dsh-libs-');
    rootfs = Directory(p.join(temporary.path, 'rootfs'));
    await rootfs.create();
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  Future<void> putLibrary(UbuntuBaseArch arch, String library) async {
    final directory = Directory(
      p.join(rootfs.path, 'usr', 'lib', arch.multiarchTriplet),
    );
    await directory.create(recursive: true);
    await File(p.join(directory.path, library)).writeAsString('stub');
  }

  test('the base packages cover the Node.js loader requirements', () {
    expect(androidBasePackages, contains('libatomic1'));
    expect(androidBasePackages, contains('ca-certificates'));
    expect(androidBasePackages, contains('libstdc++6'));
    expect(nodeRuntimeLibraries, contains('libatomic.so.1'));
  });

  test('the base packages provide the XDG Documents tool', () {
    // DSH's first-use workspace lookup refuses `$HOME`; the guest runtime
    // writes the user-dirs file itself, but `xdg-user-dir` has to be installed.
    expect(androidBasePackages, contains(GuestDocuments.package));
  });

  test('finds an installed library in the multiarch directory', () async {
    await putLibrary(UbuntuBaseArch.arm64, 'libatomic.so.1');

    expect(
      await guestHasLibrary(rootfs, UbuntuBaseArch.arm64, 'libatomic.so.1'),
      isTrue,
    );
  });

  test('a library for another guest architecture does not count', () async {
    await putLibrary(UbuntuBaseArch.arm64, 'libatomic.so.1');

    expect(
      await guestHasLibrary(rootfs, UbuntuBaseArch.amd64, 'libatomic.so.1'),
      isFalse,
    );
  });

  test('checks the unmerged /lib tree too', () async {
    final directory = Directory(p.join(rootfs.path, 'lib', 'x86_64-linux-gnu'));
    await directory.create(recursive: true);
    await File(p.join(directory.path, 'libatomic.so.1')).writeAsString('stub');

    expect(
      await guestHasLibrary(rootfs, UbuntuBaseArch.amd64, 'libatomic.so.1'),
      isTrue,
    );
  });

  test('reports a library that is not there', () async {
    expect(
      await guestHasLibrary(rootfs, UbuntuBaseArch.arm64, 'libatomic.so.1'),
      isFalse,
    );
  });
}
