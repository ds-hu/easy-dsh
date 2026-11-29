// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/update/github_release.dart';
import 'package:flutter_test/flutter_test.dart';

const String _document = '''
{
  "tag_name": "v0.2.2",
  "name": "Easy DSH v0.2.2",
  "body": "Fixed the tunnel handshake.\\n",
  "draft": false,
  "prerelease": false,
  "published_at": "2026-11-29T10:00:00Z",
  "html_url": "https://github.com/ds-hu/easy-dsh/releases/tag/v0.2.2",
  "assets": [
    {
      "name": "easy-dsh-android-arm64.apk",
      "browser_download_url": "https://example.com/download/arm64.apk",
      "size": 12345
    },
    {
      "name": "SHA256SUMS.txt",
      "browser_download_url": "https://example.com/download/SHA256SUMS.txt",
      "size": 300
    }
  ]
}
''';

void main() {
  group('parseLatestRelease', () {
    test('reads the tag, notes, page and assets', () {
      final release = parseLatestRelease(_document);
      expect(release.tag, 'v0.2.2');
      expect(release.version?.toString(), '0.2.2');
      expect(release.title, 'Easy DSH v0.2.2');
      expect(release.notes, 'Fixed the tunnel handshake.');
      expect(release.publishedAt, DateTime.utc(2026, 11, 29, 10));
      expect(
        release.pageUrl.toString(),
        'https://github.com/ds-hu/easy-dsh/releases/tag/v0.2.2',
      );
      expect(release.assets, hasLength(2));
      expect(release.assets.first.name, 'easy-dsh-android-arm64.apk');
      expect(
        release.assets.first.downloadUrl.toString(),
        'https://example.com/download/arm64.apk',
      );
      expect(release.assets.first.size, 12345);
      expect(release.assets.first.isApk, isTrue);
      expect(release.assets.last.isApk, isFalse);
      expect(release.assetNamed('SHA256SUMS.txt'), isNotNull);
      expect(release.assetNamed('missing.apk'), isNull);
      expect(release.isFinal, isTrue);
    });

    test('skips malformed assets instead of failing the release', () {
      final release = parseLatestRelease('''
{
  "tag_name": "v0.2.2",
  "assets": [
    {"name": "easy-dsh-android-arm64.apk"},
    {"browser_download_url": "https://example.com/no-name.apk"},
    {"name": "easy-dsh-android-armv7.apk",
     "browser_download_url": "https://example.com/download/armv7.apk",
     "size": -1},
    "not an object"
  ]
}
''');
      expect(release.assets, hasLength(1));
      expect(release.assets.single.name, 'easy-dsh-android-armv7.apk');
      expect(release.assets.single.size, 0);
    });

    test('falls back to a release-tag page when html_url is absent', () {
      final release = parseLatestRelease('{"tag_name": "v0.2.2"}');
      expect(release.pageUrl.toString(), '$releasesPageUrl/tag/v0.2.2');
      expect(release.notes, isEmpty);
      expect(release.assets, isEmpty);
      expect(release.publishedAt, isNull);
    });

    test('rejects a document that is not JSON', () {
      expect(() => parseLatestRelease('{not json'), throwsFormatException);
      expect(() => parseLatestRelease('[]'), throwsFormatException);
    });

    test('rejects a release without a tag', () {
      expect(() => parseLatestRelease('{}'), throwsFormatException);
      expect(
        () => parseLatestRelease('{"tag_name": "  "}'),
        throwsFormatException,
      );
    });

    test('does not treat drafts, prereleases or odd tags as final', () {
      expect(
        parseLatestRelease('{"tag_name": "v0.3.0", "draft": true}').isFinal,
        isFalse,
      );
      expect(
        parseLatestRelease('{"tag_name": "v0.3.0", "prerelease": true}')
            .isFinal,
        isFalse,
      );
      final prerelease = parseLatestRelease('{"tag_name": "v0.3.0-rc.1"}');
      expect(prerelease.version?.isPrerelease, isTrue);
      expect(prerelease.isFinal, isFalse);
      final odd = parseLatestRelease('{"tag_name": "nightly-42"}');
      expect(odd.version, isNull);
      expect(odd.versionLabel, 'nightly-42');
      expect(odd.isFinal, isFalse);
    });
  });

  group('releaseNotesSummary', () {
    test('returns short notes unchanged', () {
      expect(releaseNotesSummary('Fixed a bug.'), 'Fixed a bug.');
      expect(releaseNotesSummary('  Fixed a bug.  '), 'Fixed a bug.');
    });

    test('returns an empty string for empty notes', () {
      expect(releaseNotesSummary(''), isEmpty);
      expect(releaseNotesSummary('   \n  '), isEmpty);
    });

    test('cuts to the line budget with one ellipsis', () {
      final notes = List<String>.generate(
        10,
        (index) => 'line $index',
      ).join('\n');
      final summary = releaseNotesSummary(notes, maximumLines: 3);
      expect(summary, 'line 0\nline 1\nline 2…');
    });

    test('cuts to the character budget with one ellipsis', () {
      final summary = releaseNotesSummary('abcdefghij', maximumCharacters: 4);
      expect(summary, 'abcd…');
    });
  });
}
