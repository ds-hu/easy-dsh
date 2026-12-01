// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/environment_patch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// These tests exercise the exact files a deployed Ubuntu image needs patched.
/// The Android runtime only adds the network probe and the DNS list on top.
void main() {
  late Directory temporary;
  late Directory rootfs;
  late Directory external;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-dsh-patch-');
    rootfs = Directory(p.join(temporary.path, 'rootfs'));
    external = Directory(p.join(temporary.path, 'outside'));
    await Directory(p.join(rootfs.path, 'etc')).create(recursive: true);
    await external.create();
  });

  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  Future<void> writeOsRelease({
    String codename = 'noble',
    String version = '24.04',
  }) async {
    await File(p.join(rootfs.path, 'etc', 'os-release')).writeAsString(
      'NAME="Ubuntu"\nVERSION_ID="$version"\nVERSION_CODENAME=$codename\n',
    );
  }

  Future<GuestPatch> patch({Uri? mirror}) {
    return patchGuestEnvironment(
      rootfs,
      dnsServers: const <String>['223.5.5.5', '223.5.5.5', '1.1.1.1'],
      aptMirror:
          mirror ??
          Uri.parse('http://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/'),
    );
  }

  test(
    'rewrites resolv.conf with the chosen servers, replacing a symlink',
    () async {
      final link = Link(p.join(rootfs.path, 'etc', 'resolv.conf'));
      await link.create('../run/systemd/resolve/stub-resolv.conf');
      await writeOsRelease();

      await patch();

      final type = FileSystemEntity.typeSync(
        p.join(rootfs.path, 'etc', 'resolv.conf'),
        followLinks: false,
      );
      expect(type, FileSystemEntityType.file);
      final content = await File(p.join(rootfs.path, 'etc', 'resolv.conf'))
          .readAsString();
      expect(content.split('\n'), contains('nameserver 223.5.5.5'));
      expect(content.split('\n'), contains('nameserver 1.1.1.1'));
      expect(content, isNot(contains('127.0.0.53')));
      expect(content, contains('options edns0 trust-ad'));
    },
  );

  test('writes deb822 apt sources and backs up the originals', () async {
    await writeOsRelease();
    final sourcesDir = Directory(
      p.join(rootfs.path, 'etc', 'apt', 'sources.list.d'),
    );
    await sourcesDir.create(recursive: true);
    await File(p.join(rootfs.path, 'etc', 'apt', 'sources.list'))
        .writeAsString('deb http://ports.ubuntu.com/ubuntu-ports noble main\n');
    await File(p.join(sourcesDir.path, 'ubuntu.sources')).writeAsString(
      'Types: deb\nURIs: http://ports.ubuntu.com/ubuntu-ports\nSuites: noble\n',
    );

    await patch();

    final sources = await File(p.join(sourcesDir.path, 'ubuntu.sources'))
        .readAsString();
    expect(
      sources,
      contains('URIs: http://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports'),
    );
    expect(sources, contains('Suites: noble noble-updates noble-backports'));
    expect(sources, contains('Suites: noble-security'));
    expect(
      sources,
      contains('Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg'),
    );
    expect(
      await File(p.join(sourcesDir.path, 'ubuntu.sources.easy-dsh-bak'))
          .exists(),
      isTrue,
    );
    final legacy = await File(p.join(rootfs.path, 'etc', 'apt', 'sources.list'))
        .readAsString();
    expect(legacy, contains('Replaced by sources.list.d/ubuntu.sources'));
    expect(
      await File(p.join(rootfs.path, 'etc', 'apt', 'sources.list.easy-dsh-bak'))
          .exists(),
      isTrue,
    );
  });

  test('keeps existing apt sources when no mirror was chosen', () async {
    await writeOsRelease();
    final sourcesDir = Directory(
      p.join(rootfs.path, 'etc', 'apt', 'sources.list.d'),
    );
    await sourcesDir.create(recursive: true);
    final sourceFile = File(p.join(sourcesDir.path, 'ubuntu.sources'));
    const original = 'Types: deb\nURIs: http://ports.ubuntu.com/ubuntu-ports\n';
    await sourceFile.writeAsString(original);

    await patchGuestEnvironment(rootfs, dnsServers: const <String>['1.1.1.1']);

    expect(await sourceFile.readAsString(), original);
  });

  test('appoints apt timeouts without duplicating entries', () async {
    await writeOsRelease();
    await patch();
    await patch();
    final config = await File(
      p.join(rootfs.path, 'etc', 'apt', 'apt.conf.d', '99-easy-dsh'),
    ).readAsString();
    expect(config, contains('Acquire::ForceIPv4 "true";'));
    expect(config, contains('Acquire::Retries "2";'));
    expect(config.split('Acquire::Retries').length, 2);
  });

  test('adds the Android network groups exactly once', () async {
    await writeOsRelease();
    await File(
      p.join(rootfs.path, 'etc', 'group'),
    ).writeAsString('root:x:0:\nnogroup:x:65534:\nandroid_gid_3003:x:3003:\n');

    await patch();
    await patch();

    final group = await File(p.join(rootfs.path, 'etc', 'group'))
        .readAsString();
    expect('android_gid_3003:x:3003:'.allMatches(group), hasLength(1));
    expect(group, contains('android_gid_9997:x:9997:'));
  });

  test('writes hosts, hostname and a C.UTF-8 locale', () async {
    await writeOsRelease();
    await File(p.join(rootfs.path, 'etc', 'hosts'))
        .writeAsString('127.0.0.1 localhost\n');

    await patch();
    await patch();

    final hosts = await File(p.join(rootfs.path, 'etc', 'hosts'))
        .readAsString();
    expect(hosts, contains('127.0.0.1 localhost'));
    expect('127.0.0.1 localhost'.allMatches(hosts), hasLength(1));
    expect(hosts, contains('127.0.0.1 easy-dsh'));
    expect('127.0.0.1 easy-dsh'.allMatches(hosts), hasLength(1));
    expect(
      '::1 localhost ip6-localhost ip6-loopback'.allMatches(hosts),
      hasLength(1),
    );
    expect(
      await File(p.join(rootfs.path, 'etc', 'hostname')).readAsString(),
      'easy-dsh\n',
    );
    expect(
      await File(p.join(rootfs.path, 'etc', 'default', 'locale'))
          .readAsString(),
      'LANG=C.UTF-8\n',
    );
  });

  test('reports codename and version it read from os-release', () async {
    await writeOsRelease(codename: 'jammy', version: '22.04');
    final result = await patch();
    expect(result.codename, 'jammy');
    expect(result.versionId, '22.04');
    expect(result.dnsServers, <String>['223.5.5.5', '1.1.1.1']);
  });

  test(
    'refuses to follow a symlinked etc directory out of the rootfs',
    () async {
      await Directory(p.join(rootfs.path, 'etc')).delete(recursive: true);
      await Link(p.join(rootfs.path, 'etc')).create(external.path);

      await expectLater(patch(), throwsA(isA<FileSystemException>()));
    },
  );

  test('os-release readers tolerate missing and quoted files', () async {
    expect(await ubuntuCodename(rootfs), isNull);
    await File(p.join(rootfs.path, 'etc', 'os-release'))
        .writeAsString('VERSION_ID="24.04"\nUBUNTU_CODENAME=noble\n');
    expect(await ubuntuCodename(rootfs), 'noble');
    expect(await ubuntuVersionId(rootfs), '24.04');
  });

  test(
    'guestDnsServers keeps the phone resolver first and drops useless entries',
    () {
      final servers = guestDnsServers(
        systemServers: const <String>[
          '192.168.1.1',
          ' ',
          '127.0.0.1',
          'not-an-ip',
          '1.1.1.1',
        ],
      );
      expect(servers.first, '192.168.1.1');
      expect(servers, contains('223.5.5.5'));
      expect(servers, isNot(contains('127.0.0.1')));
      expect(servers, isNot(contains('not-an-ip')));
      expect(servers.where((server) => server == '1.1.1.1'), hasLength(1));
      expect(servers.length, lessThanOrEqualTo(6));
    },
  );
}
