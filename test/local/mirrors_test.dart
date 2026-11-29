// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/mirrors.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mirror order and the racing picker decide whether a deployment in a
/// restricted network succeeds, so both are pinned without a phone.
void main() {
  group('ubuntuAptMirrors', () {
    test('arm64 uses the ports archive and lists China mirrors', () {
      final mirrors = ubuntuAptMirrors('arm64');
      expect(mirrors.first.toString(), 'http://ports.ubuntu.com/ubuntu-ports/');
      expect(
        mirrors.every((uri) => uri.path == '/ubuntu-ports/'),
        isTrue,
        reason: 'every candidate must carry the same archive layout',
      );
      expect(
        mirrors.map((uri) => uri.host),
        containsAll(<String>[
          'mirrors.tuna.tsinghua.edu.cn',
          'mirrors.aliyun.com',
          'repo.huaweicloud.com',
        ]),
      );
      expect(
        mirrors.every((uri) => uri.scheme == 'http'),
        isTrue,
        reason: 'a fresh rootfs may not have ca-certificates for apt yet',
      );
    });

    test('amd64 uses the main archive, not ports', () {
      final mirrors = ubuntuAptMirrors('amd64');
      expect(mirrors.first.toString(), 'http://archive.ubuntu.com/ubuntu/');
      expect(mirrors.every((uri) => uri.path == '/ubuntu/'), isTrue);
    });

    test('is unmodifiable', () {
      expect(
        () => ubuntuAptMirrors('arm64').add(Uri.parse('http://x')),
        throwsUnsupportedError,
      );
    });
  });

  group('ubuntuRootfsMirrors', () {
    test('maps the official cdimage path onto the mirrors', () {
      final official = Uri.parse(
        'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/'
        'ubuntu-base-24.04.5-base-arm64.tar.gz',
      );
      final mirrors = ubuntuRootfsMirrors(official);
      expect(mirrors.first, official);
      expect(mirrors[1].host, 'mirrors.tuna.tsinghua.edu.cn');
      expect(
        mirrors[1].path,
        '/ubuntu-cdimage/ubuntu-base/releases/24.04/release/'
        'ubuntu-base-24.04.5-base-arm64.tar.gz',
      );
      expect(mirrors[2].host, 'repo.huaweicloud.com');
      expect(mirrors[2].path, startsWith('/ubuntu-cdimage/'));
      expect(mirrors, hasLength(4));
      expect(mirrors[3].host, 'mirrors.ustc.edu.cn');
    });
  });

  test(
    'node and npm candidates ship the mirror layouts the parser expects',
    () {
      expect(nodeDistMirrors(), hasLength(4));
      expect(
        nodeDistMirrors()[1].toString(),
        'https://npmmirror.com/mirrors/node/',
      );
      expect(
        nodeDistMirrors().map((uri) => uri.host),
        containsAll(<String>[
          'nodejs.org',
          'npmmirror.com',
          'mirrors.huaweicloud.com',
          'mirrors.cloud.tencent.com',
        ]),
      );
      expect(
        ubuntuReleaseBases('24.04').first.toString(),
        startsWith('https://cdimage.ubuntu.com/'),
      );
      expect(npmRegistryMirrors().last.host, 'registry.npmmirror.com');
    },
  );

  group('firstReachable', () {
    test('returns the fastest successful candidate', () async {
      final winner = await firstReachable(
        <Uri>[
          Uri.parse('http://slow.example/'),
          Uri.parse('http://fast.example/'),
          Uri.parse('http://dead.example/'),
        ],
        probe: (uri) async {
          switch (uri.host) {
            case 'slow.example':
              await Future<void>.delayed(const Duration(milliseconds: 60));
              return true;
            case 'fast.example':
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return true;
            default:
              return false;
          }
        },
      );
      expect(winner.toString(), 'http://fast.example/');
    });

    test('skips probes that throw or exceed the timeout', () async {
      final winner = await firstReachable(
        <Uri>[
          Uri.parse('http://broken/'),
          Uri.parse('http://hang/'),
          Uri.parse('http://ok/'),
        ],
        timeout: const Duration(milliseconds: 20),
        probe: (uri) async {
          if (uri.host == 'broken') throw const SocketException('boom');
          if (uri.host == 'hang') {
            await Future<void>.delayed(const Duration(seconds: 1));
            return true;
          }
          return true;
        },
      );
      expect(winner.toString(), 'http://ok/');
    });

    test('returns null when nothing answers, and for an empty list', () async {
      expect(
        await firstReachable(<Uri>[
          Uri.parse('http://a/'),
          Uri.parse('http://b/'),
        ], probe: (_) async => false),
        isNull,
      );
      expect(
        await firstReachable(const <Uri>[], probe: (_) async => true),
        isNull,
      );
    });
  });

  group('firstFetched', () {
    test('returns the first body that arrives', () async {
      final found = await firstFetched(
        <Uri>[Uri.parse('http://a/'), Uri.parse('http://b/')],
        fetch: (uri) async {
          if (uri.host == 'a') throw const SocketException('down');
          return uri.host;
        },
      );
      expect(found, isNotNull);
      expect(found!.$2, 'b');
    });

    test('returns null when every fetch fails', () async {
      expect(
        await firstFetched(<Uri>[
          Uri.parse('http://a/'),
        ], fetch: (_) async => throw const SocketException('down')),
        isNull,
      );
    });
  });
}
