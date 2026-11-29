// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

const String _directoryHtml = '''
<html><body><pre>
<a href="ubuntu-base-26.04.1-base-arm64.tar.gz">ubuntu-base-26.04.1-base-arm64.tar.gz</a>                 2026-09-01 06:42   59M
<a href="ubuntu-base-26.04.1-base-amd64.tar.gz">ubuntu-base-26.04.1-base-amd64.tar.gz</a>                 2026-09-01 06:43   62M
<a href="ubuntu-base-24.04.2-base-arm64.tar.gz">ubuntu-base-24.04.2-base-arm64.tar.gz</a>                 2026-05-01 06:42   55M
<a href="ubuntu-base-26.04.1-base-riscv64.tar.gz">ubuntu-base-26.04.1-base-riscv64.tar.gz</a>               2026-09-01 06:44   50M
</pre></body></html>
''';

const String _directoryHtmlNoSizes = '''
<a href="ubuntu-base-26.04.1-base-arm64.tar.gz">ubuntu-base-26.04.1-base-arm64.tar.gz</a>
''';

void main() {
  group('parseUbuntuBaseDirectory', () {
    test('reads the matching archive with its size', () {
      final releases = parseUbuntuBaseDirectory(
        _directoryHtml,
        arch: 'arm64',
        series: '26.04',
      );
      expect(releases, hasLength(1));
      final release = releases.single;
      expect(release.version, '26.04.1');
      expect(release.series, '26.04');
      expect(release.arch, 'arm64');
      expect(release.bytes, 59 * 1024 * 1024);
      expect(release.sha256, isNull);
      expect(
        release.download,
        Uri.parse(
          'https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release/'
          'ubuntu-base-26.04.1-base-arm64.tar.gz',
        ),
      );
    });

    test('keeps an absolute link as written', () {
      final releases = parseUbuntuBaseDirectory(
        '<a href="https://mirror.example/ubuntu-base-26.04.1-base-arm64'
        '.tar.gz">x</a>',
        arch: 'arm64',
        series: '26.04',
      );
      expect(
        releases.single.download,
        Uri.parse(
          'https://mirror.example/ubuntu-base-26.04.1-base-arm64.tar.gz',
        ),
      );
    });

    test('returns an empty list when the architecture is missing', () {
      expect(
        parseUbuntuBaseDirectory(
          _directoryHtml,
          arch: 'ppc64el',
          series: '26.04',
        ),
        isEmpty,
      );
    });

    test('returns an empty list for an unknown series', () {
      expect(
        parseUbuntuBaseDirectory(
          _directoryHtml,
          arch: 'arm64',
          series: '28.04',
        ),
        isEmpty,
      );
    });

    test('copes with a listing that shows no sizes', () {
      final releases = parseUbuntuBaseDirectory(
        _directoryHtmlNoSizes,
        arch: 'arm64',
        series: '26.04',
      );
      expect(releases, hasLength(1));
      expect(releases.single.bytes, isNull);
    });

    test('copes with malformed HTML', () {
      expect(
        parseUbuntuBaseDirectory(
          'not a listing at all',
          arch: 'arm64',
          series: '26.04',
        ),
        isEmpty,
      );
      expect(
        parseUbuntuBaseDirectory(
          '<a href="ubuntu-base-26.04.1-base-arm64.tar.gz"',
          arch: 'arm64',
          series: '26.04',
        ),
        hasLength(1),
      );
    });
  });

  group('parseSha256Sums', () {
    test('maps archive names to lowercase digests', () {
      final first = 'a' * 64;
      final second = 'B' * 64;
      final sums = parseSha256Sums(
        '$first  ubuntu-base-26.04.1-base-arm64.tar.gz\n'
        '$second *ubuntu-base-24.04.2-base-arm64.tar.gz\n',
      );
      expect(sums, hasLength(2));
      expect(sums['ubuntu-base-26.04.1-base-arm64.tar.gz'], first);
      expect(
        sums['ubuntu-base-24.04.2-base-arm64.tar.gz'],
        second.toLowerCase(),
      );
    });

    test('strips a path from the file name', () {
      final hash = 'c' * 64;
      final sums = parseSha256Sums(
        '$hash  pool/ubuntu-base-26.04.1-base-amd64.tar.gz',
      );
      expect(sums['ubuntu-base-26.04.1-base-amd64.tar.gz'], hash);
    });

    test('ignores malformed lines instead of failing', () {
      final hash = 'd' * 64;
      final sums = parseSha256Sums(
        'not a hash  broken.tar.gz\n'
        'deadbeef  too-short.tar.gz\n'
        '$hash  good.tar.gz\n'
        '\n',
      );
      expect(sums, hasLength(1));
      expect(sums['good.tar.gz'], hash);
    });

    test('returns an empty map for empty input', () {
      expect(parseSha256Sums(''), isEmpty);
      expect(parseSha256Sums('\n\n'), isEmpty);
    });
  });
}
