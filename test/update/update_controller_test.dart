// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh/src/update/github_release.dart';
import 'package:easy_dsh/src/update/update_controller.dart';
import 'package:easy_dsh/src/update/update_platform.dart';
import 'package:easy_dsh/src/update/update_selection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/update.dart';

void main() {
  group('check', () {
    test('offers a newer release and the APK for this device', () async {
      final platform = FakeUpdatePlatform();
      final requested = <Uri>[];
      final controller = testUpdateController(
        fetchRelease: fakeReleaseFetcher(requested: requested),
        platform: platform,
      );
      addTearDown(controller.dispose);
      expect(controller.status, UpdateStatus.idle);

      await controller.check();

      expect(controller.status, UpdateStatus.available);
      expect(controller.release?.versionLabel, '0.3.0');
      expect(controller.release?.notes, contains('tunnel handshake'));
      expect(controller.candidate?.asset.name, arm64Asset);
      expect(controller.candidate?.fileName, 'easy-dsh-0.3.0-arm64.apk');
      expect(controller.downloadedFile, isNull);
      expect(controller.checkFailure, isNull);
      expect(requested.single, Uri.parse(latestReleaseApiUrl));
    });

    test('reports the installed build as current', () async {
      final controller = testUpdateController(
        fetchRelease: fakeReleaseFetcher(
          document: updateReleaseDocument(tag: 'v0.2.1'),
        ),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.upToDate);
      expect(controller.release?.tag, 'v0.2.1');
      expect(controller.candidate, isNull);
    });

    test('ignores drafts and prereleases', () async {
      final controller = testUpdateController(
        fetchRelease: fakeReleaseFetcher(
          document: updateReleaseDocument(draft: true),
        ),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.upToDate);
    });

    test('reports a network failure without throwing', () async {
      final controller = testUpdateController(
        fetchRelease: fakeReleaseFetcher(error: StateError('offline')),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.error);
      expect(controller.checkFailure, UpdateFailure.network);
    });

    test('reports an unreadable document without throwing', () async {
      final controller = testUpdateController(
        fetchRelease: fakeReleaseFetcher(document: '{not json'),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.error);
      expect(controller.checkFailure, UpdateFailure.unreadable);
    });

    test('offers the release page on a platform without APKs', () async {
      final platform = FakeUpdatePlatform();
      final controller = testUpdateController(
        android: false,
        platform: platform,
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.available);
      expect(controller.candidate, isNull);
      expect(platform.abiQueries, 0);
    });

    test('falls back to the first APK when the ABIs cannot be read', () async {
      final controller = testUpdateController(
        platform: FakeUpdatePlatform(abis: const <String>[]),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.available);
      expect(controller.candidate?.asset.name, arm64Asset);
    });

    test('offers the first APK when the ABI channel throws', () async {
      final controller = testUpdateController(
        platform: FakeUpdatePlatform(abisError: true),
      );
      addTearDown(controller.dispose);

      await controller.check();

      expect(controller.status, UpdateStatus.available);
      expect(controller.candidate?.asset.name, arm64Asset);
    });

    test('checking again clears an earlier download', () async {
      final controller = testUpdateController();
      addTearDown(controller.dispose);
      await controller.check();
      await controller.download();
      expect(controller.downloadedFile, isNotNull);

      await controller.check();

      expect(controller.downloadedFile, isNull);
      expect(controller.received, 0);
    });

    test('retries after a failure', () async {
      var offline = true;
      final controller = testUpdateController(
        fetchRelease: (uri) async {
          if (offline) throw StateError('offline');
          return updateReleaseDocument();
        },
      );
      addTearDown(controller.dispose);
      await controller.check();
      expect(controller.status, UpdateStatus.error);

      offline = false;
      await controller.check();

      expect(controller.status, UpdateStatus.available);
      expect(controller.checkFailure, isNull);
    });
  });

  group('download', () {
    test('reports progress and keeps the prepared file', () async {
      final controller = testUpdateController();
      addTearDown(controller.dispose);
      await controller.check();
      final received = <int>[];
      controller.addListener(() => received.add(controller.received));

      await controller.download();

      expect(controller.downloading, isFalse);
      expect(controller.downloadFailure, isNull);
      expect(
        controller.downloadedFile?.path,
        endsWith('easy-dsh-0.3.0-arm64.apk'),
      );
      expect(received, contains(8));
      expect(controller.received, 8);
      expect(controller.total, 8);
      expect(controller.progress, 1.0);
    });

    test('reports a failed download without throwing', () async {
      final controller = testUpdateController(
        prepareApk: fakeApkPreparer(fail: true),
      );
      addTearDown(controller.dispose);
      await controller.check();

      await controller.download();

      expect(controller.downloading, isFalse);
      expect(controller.downloadFailure, UpdateFailure.download);
      expect(controller.downloadedFile, isNull);
    });

    test('is busy while the download runs', () async {
      final completer = Completer<File>();
      final controller = testUpdateController(
        prepareApk: (
          UpdateCandidate candidate, {
          required void Function(int received, int? total) onProgress,
        }) => completer.future,
      );
      addTearDown(controller.dispose);
      await controller.check();

      final pending = controller.download();
      expect(controller.downloading, isTrue);

      completer.complete(File('/tmp/${controller.candidate!.fileName}'));
      await pending;

      expect(controller.downloading, isFalse);
      expect(controller.downloadedFile, isNotNull);
    });

    test('does nothing without an available APK', () async {
      final controller = testUpdateController(android: false);
      addTearDown(controller.dispose);
      await controller.check();

      await controller.download();

      expect(controller.downloading, isFalse);
      expect(controller.downloadedFile, isNull);
      expect(controller.downloadFailure, isNull);
    });
  });

  group('install', () {
    test('hands the downloaded file to the platform installer', () async {
      final platform = FakeUpdatePlatform();
      final controller = testUpdateController(platform: platform);
      addTearDown(controller.dispose);
      await controller.check();
      await controller.download();

      final launched = await controller.install();

      expect(launched, isTrue);
      expect(controller.installing, isFalse);
      expect(controller.installResult?.launched, isTrue);
      expect(platform.installedPaths.single, controller.downloadedFile?.path);
    });

    test('keeps the platform diagnostic when the installer refuses', () async {
      final platform = FakeUpdatePlatform(
        result: const UpdateInstallResult.failed(
          UpdateInstallFailure.signatureMismatch,
          detail: 'different key',
        ),
      );
      final controller = testUpdateController(platform: platform);
      addTearDown(controller.dispose);
      await controller.check();
      await controller.download();

      final launched = await controller.install();

      expect(launched, isFalse);
      expect(
        controller.installResult?.failure,
        UpdateInstallFailure.signatureMismatch,
      );
      expect(controller.installResult?.detail, 'different key');
    });

    test('does nothing before an APK was downloaded', () async {
      final platform = FakeUpdatePlatform();
      final controller = testUpdateController(platform: platform);
      addTearDown(controller.dispose);
      await controller.check();

      expect(await controller.install(), isFalse);
      expect(platform.installedPaths, isEmpty);
    });
  });

  group('openInstallSettings', () {
    test('forwards the request to the platform', () async {
      final platform = FakeUpdatePlatform();
      final controller = testUpdateController(platform: platform);

      expect(await controller.openInstallSettings(), isTrue);
      expect(platform.installSettingsQueries, 1);
    });
  });

  group('openReleasePage', () {
    test('opens the release page once a release was read', () async {
      final opened = <Uri>[];
      final controller = testUpdateController(
        openLink: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.check();

      expect(await controller.openReleasePage(), isTrue);
      expect(
        opened.single.toString(),
        'https://github.com/ds-hu/easy-dsh/releases/tag/v0.3.0',
      );
    });

    test('does nothing before a check ran', () async {
      final controller = testUpdateController();
      addTearDown(controller.dispose);

      expect(await controller.openReleasePage(), isFalse);
    });
  });
  group('launch prompt', () {
    test('only a prompting check offers the prompt', () async {
      final controller = testUpdateController();
      addTearDown(controller.dispose);

      await controller.check();
      expect(controller.status, UpdateStatus.available);
      expect(controller.promptPending, isFalse);

      await controller.check(prompt: true);
      expect(controller.promptPending, isTrue);
    });

    test('later closes the prompt for this run only', () async {
      final controller = testUpdateController();
      addTearDown(controller.dispose);
      await controller.check(prompt: true);
      expect(controller.promptPending, isTrue);

      controller.later();

      expect(controller.promptPending, isFalse);
      expect(controller.status, UpdateStatus.available);
      expect(controller.skippedVersion, isNull);
    });

    test('skip persists the release and suppresses the prompt', () async {
      final store = MemoryUpdateSkipStore();
      final controller = testUpdateController(skipStore: store);
      addTearDown(controller.dispose);
      await controller.check(prompt: true);
      expect(controller.promptPending, isTrue);

      await controller.skipRelease();

      expect(controller.promptPending, isFalse);
      expect(controller.skippedVersion, 'v0.3.0');
      expect(store.skipped, 'v0.3.0');
    });

    test('a stored skip suppresses the prompt for that release only', () async {
      final store = MemoryUpdateSkipStore(skipped: 'v0.3.0');
      final controller = testUpdateController(skipStore: store);
      addTearDown(controller.dispose);

      await controller.check(prompt: true);

      expect(controller.status, UpdateStatus.available);
      expect(controller.skippedVersion, 'v0.3.0');
      expect(controller.promptPending, isFalse);

      await controller.clearSkippedRelease();
      expect(controller.skippedVersion, isNull);
      expect(store.writes.last, isNull);
    });

    test('a newer release is offered even after a skip', () async {
      final store = MemoryUpdateSkipStore(skipped: 'v0.3.0');
      final controller = testUpdateController(
        skipStore: store,
        fetchRelease: fakeReleaseFetcher(
          document: updateReleaseDocument(tag: 'v0.4.0'),
        ),
      );
      addTearDown(controller.dispose);

      await controller.check(prompt: true);

      expect(controller.skippedVersion, 'v0.3.0');
      expect(controller.promptPending, isTrue);
    });
  });
}
