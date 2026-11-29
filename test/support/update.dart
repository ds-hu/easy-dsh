// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/platform/link_opener.dart';
import 'package:easy_dsh/src/storage/update_skip_store.dart';
import 'package:easy_dsh/src/update/apk_download.dart';
import 'package:easy_dsh/src/update/github_release.dart';
import 'package:easy_dsh/src/update/release_client.dart';
import 'package:easy_dsh/src/update/update_controller.dart';
import 'package:easy_dsh/src/update/update_platform.dart';
import 'package:easy_dsh/src/update/update_selection.dart';

/// The APK names the Android build workflow publishes.
const String arm64Asset = 'easy-dsh-android-arm64.apk';

/// The 32-bit ARM APK name.
const String armv7Asset = 'easy-dsh-android-armv7.apk';

/// The emulator APK name.
const String x86_64Asset = 'easy-dsh-android-x86_64.apk';

/// Builds the GitHub `releases/latest` document a check reads.
String updateReleaseDocument({
  String tag = 'v0.3.0',
  String notes = '## Changes\n\n- Fixed the tunnel handshake.\n',
  bool draft = false,
  bool prerelease = false,
  List<String> assets = const [arm64Asset, armv7Asset, x86_64Asset],
  int assetSize = 8,
}) => jsonEncode(<String, Object?>{
  'tag_name': tag,
  'name': 'Easy DSH $tag',
  'body': notes,
  'draft': draft,
  'prerelease': prerelease,
  'published_at': '2026-11-29T00:00:00Z',
  'html_url': 'https://github.com/ds-hu/easy-dsh/releases/tag/$tag',
  'assets': <Map<String, Object?>>[
    for (final name in assets)
      <String, Object?>{
        'name': name,
        'browser_download_url':
            'https://github.com/ds-hu/easy-dsh/releases/download/$tag/$name',
        'size': assetSize,
      },
  ],
});

/// A fake [UpdatePlatform]: scripted ABIs, recorded installs, no device.
final class FakeUpdatePlatform implements UpdatePlatform {
  /// Creates the fake.
  FakeUpdatePlatform({
    this.abis = const <String>['arm64-v8a'],
    this.abisError = false,
    this.result = const UpdateInstallResult.launched(),
  });

  /// The ABIs [supportedAbis] answers.
  final List<String> abis;

  /// Whether [supportedAbis] throws instead of answering.
  final bool abisError;

  /// What [installApk] answers.
  final UpdateInstallResult result;

  /// Paths handed to [installApk], in order.
  final List<String> installedPaths = <String>[];

  /// How often [supportedAbis] was asked.
  int abiQueries = 0;

  /// How often [openInstallSettings] was asked.
  int installSettingsQueries = 0;

  /// Whether [openInstallSettings] reports success.
  bool settingsOpened = true;

  @override
  Future<List<String>> supportedAbis() async {
    abiQueries++;
    if (abisError) throw StateError('the update channel is unavailable');
    return abis;
  }

  @override
  Future<UpdateInstallResult> installApk(String path) async {
    installedPaths.add(path);
    return result;
  }

  @override
  Future<bool> openInstallSettings() async {
    installSettingsQueries++;
    return settingsOpened;
  }
}

/// A fake [ApkPreparer]: reports [size] bytes and returns a file that need not
/// exist, so no test touches a disk.
ApkPreparer fakeApkPreparer({bool fail = false, int? size}) =>
    (
      UpdateCandidate candidate, {
      required void Function(int received, int? total) onProgress,
    }) async {
      if (fail) throw StateError('the fake download failed');
      final reported = size ?? candidate.asset.size;
      onProgress(reported, reported);
      return File('/tmp/easy-dsh-update-test/${candidate.fileName}');
    };

/// A fake [ReleaseFetcher] that answers with a release document.
ReleaseFetcher fakeReleaseFetcher({
  String? document,
  Object? error,
  List<Uri>? requested,
}) => (uri) async {
  requested?.add(uri);
  if (error != null) throw error;
  return document ?? updateReleaseDocument();
};

/// An in-memory [UpdateSkipStore]: a skipped release the test can inspect.
final class MemoryUpdateSkipStore implements UpdateSkipStore {
  /// Creates a store, optionally already holding [skipped].
  MemoryUpdateSkipStore({this.skipped});

  /// The stored tag, visible to the test.
  String? skipped;

  /// Every value written, in order.
  final List<String?> writes = <String?>[];

  @override
  Future<String?> read() async => skipped;

  @override
  Future<void> write(String? version) async {
    skipped = version;
    writes.add(version);
  }
}

/// A controller wired only to fakes: no network, no channel, no file system.
UpdateController testUpdateController({
  String installedVersion = '0.2.1',
  bool android = true,
  ReleaseFetcher? fetchRelease,
  ApkPreparer? prepareApk,
  UpdatePlatform? platform,
  LinkOpener? openLink,
  UpdateSkipStore? skipStore,
}) => UpdateController(
  installedVersion: installedVersion,
  android: android,
  fetchRelease: fetchRelease ?? fakeReleaseFetcher(),
  prepareApk: prepareApk ?? fakeApkPreparer(),
  platform: platform ?? FakeUpdatePlatform(),
  openLink: openLink ?? (uri) async => true,
  skipStore: skipStore,
);

/// Parses a fixture release the way a controller would see it.
GitHubRelease testRelease({
  String tag = 'v0.3.0',
  String notes = '## Changes\n\n- Fixed the tunnel handshake.\n',
  List<String> assets = const [arm64Asset, armv7Asset, x86_64Asset],
  int assetSize = 8,
}) => parseLatestRelease(
  updateReleaseDocument(
    tag: tag,
    notes: notes,
    assets: assets,
    assetSize: assetSize,
  ),
);
