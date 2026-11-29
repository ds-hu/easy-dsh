// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/update/github_release.dart';
import 'package:easy_dsh/src/update/update_selection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/update.dart';

void main() {
  group('androidAssetArch', () {
    test('maps the ABI names Android reports', () {
      expect(androidAssetArch('arm64-v8a'), 'arm64');
      expect(androidAssetArch('armeabi-v7a'), 'armv7');
      expect(androidAssetArch('x86_64'), 'x86_64');
    });

    test('returns null for names no asset is published under', () {
      expect(androidAssetArch('armeabi'), isNull);
      expect(androidAssetArch('riscv64'), isNull);
      expect(androidAssetArch(''), isNull);
    });
  });

  group('selectAndroidUpdate', () {
    test('picks the asset matching the first supported ABI', () {
      final candidate = selectAndroidUpdate(testRelease(), const [
        'x86_64',
        'arm64-v8a',
      ]);
      expect(candidate, isNotNull);
      expect(candidate!.asset.name, x86_64Asset);
      expect(candidate.arch, 'x86_64');
      expect(candidate.fileName, 'easy-dsh-0.3.0-x86_64.apk');
    });

    test('picks the 64-bit ARM asset for a phone', () {
      final candidate = selectAndroidUpdate(testRelease(), const ['arm64-v8a']);
      expect(candidate?.asset.name, arm64Asset);
      expect(candidate?.fileName, 'easy-dsh-0.3.0-arm64.apk');
    });

    test('skips supported ABIs without a matching asset', () {
      final release = testRelease(assets: const [armv7Asset]);
      final candidate = selectAndroidUpdate(release, const [
        'arm64-v8a',
        'armeabi-v7a',
      ]);
      expect(candidate?.asset.name, armv7Asset);
      expect(candidate?.arch, 'armv7');
    });

    test('prefers a universal asset over an unknown APK', () {
      final release = testRelease(
        assets: const ['easy-dsh-android-universal.apk', 'other.apk'],
      );
      final candidate = selectAndroidUpdate(release, const ['arm64-v8a']);
      expect(candidate?.asset.name, 'easy-dsh-android-universal.apk');
      expect(candidate?.arch, 'universal');
    });

    test('falls back to the first APK for a future architecture', () {
      final release = testRelease(
        assets: const ['SHA256SUMS.txt', 'easy-dsh-android-riscv64.apk'],
      );
      final candidate = selectAndroidUpdate(release, const ['riscv64']);
      expect(candidate?.asset.name, 'easy-dsh-android-riscv64.apk');
      expect(candidate?.arch, 'riscv64');
    });

    test('returns null when the release attaches no APK', () {
      final release = testRelease(assets: const ['SHA256SUMS.txt']);
      expect(selectAndroidUpdate(release, const ['arm64-v8a']), isNull);
    });
  });

  group('isNewerRelease', () {
    test('offers a newer final release', () {
      expect(isNewerRelease(testRelease(tag: 'v0.3.0'), '0.2.1'), isTrue);
      expect(isNewerRelease(testRelease(tag: 'v1.0.0'), '0.9.9'), isTrue);
    });

    test('does not offer the same or an older release', () {
      expect(isNewerRelease(testRelease(tag: 'v0.2.1'), '0.2.1'), isFalse);
      expect(isNewerRelease(testRelease(tag: 'v0.2.0'), '0.2.1'), isFalse);
    });

    test('does not offer drafts or prereleases', () {
      final draft = parseLatestRelease(
        updateReleaseDocument(tag: 'v0.3.0', draft: true),
      );
      expect(isNewerRelease(draft, '0.2.1'), isFalse);
      final prerelease = parseLatestRelease(
        updateReleaseDocument(tag: 'v0.3.0', prerelease: true),
      );
      expect(isNewerRelease(prerelease, '0.2.1'), isFalse);
      final rc = parseLatestRelease(updateReleaseDocument(tag: 'v0.3.0-rc.1'));
      expect(isNewerRelease(rc, '0.2.1'), isFalse);
    });

    test('never compares versions it cannot read', () {
      final odd = parseLatestRelease(updateReleaseDocument(tag: 'nightly'));
      expect(isNewerRelease(odd, '0.2.1'), isFalse);
      expect(isNewerRelease(testRelease(tag: 'v0.3.0'), 'dev'), isFalse);
    });
  });
}
