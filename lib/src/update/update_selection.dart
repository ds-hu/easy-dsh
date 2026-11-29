// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';

import 'github_release.dart';

/// The prefix every Android asset in a release is named under.
const String androidAssetPrefix = 'easy-dsh-android-';

/// Maps an Android ABI (`Build.SUPPORTED_ABIS`) to the release asset token.
///
/// The build workflow names the split APKs after the architecture token Flutter
/// uses (`arm64`, `armv7`, `x86_64`), not after the Android ABI names
/// (`arm64-v8a`, `armeabi-v7a`, `x86_64`), so the two vocabularies are mapped
/// here once.
String? androidAssetArch(String abi) => switch (abi) {
  'arm64-v8a' => 'arm64',
  'armeabi-v7a' => 'armv7',
  'x86_64' => 'x86_64',
  _ => null,
};

/// The release APK this device should install.
final class UpdateCandidate {
  /// Creates a candidate.
  const UpdateCandidate({
    required this.release,
    required this.asset,
    required this.arch,
  });

  /// The release the APK belongs to.
  final GitHubRelease release;

  /// The APK to download.
  final ReleaseAsset asset;

  /// The architecture token used in the download file name: `arm64`, `armv7`,
  /// `x86_64`, `universal`, or the asset's own token when a future release
  /// attaches another `.apk`.
  final String arch;

  /// The version this candidate would install, for labels and file names.
  String get versionLabel => release.version?.toString() ?? release.tag;

  /// A stable file name for the downloaded APK, e.g.
  /// `easy-dsh-0.2.2-arm64.apk`.
  String get fileName => 'easy-dsh-$versionLabel-$arch.apk';
}

/// Picks the APK a release ships for a device reporting [supportedAbis].
///
/// [supportedAbis] is Android's `Build.SUPPORTED_ABIS`, most preferred first.
/// An exact per-architecture asset wins over a `universal` asset, which wins
/// over any other `.apk` a future release might attach; null means the release
/// has no APK at all.
UpdateCandidate? selectAndroidUpdate(
  GitHubRelease release,
  List<String> supportedAbis,
) {
  final seen = <String>{};
  for (final abi in supportedAbis) {
    final arch = androidAssetArch(abi);
    if (arch == null || !seen.add(arch)) continue;
    final asset = release.assetNamed('$androidAssetPrefix$arch.apk');
    if (asset != null) {
      return UpdateCandidate(release: release, asset: asset, arch: arch);
    }
  }
  final universal = release.assetNamed('${androidAssetPrefix}universal.apk');
  if (universal != null) {
    return UpdateCandidate(
      release: release,
      asset: universal,
      arch: 'universal',
    );
  }
  for (final asset in release.assets) {
    if (!asset.isApk) continue;
    return UpdateCandidate(
      release: release,
      asset: asset,
      arch: _archFromAssetName(asset.name),
    );
  }
  return null;
}

/// Whether [release] is a final release strictly newer than [installedVersion].
///
/// Unparseable versions never offer an update: the app would not know what it
/// is comparing. GitHub's `releases/latest` skips drafts and prereleases
/// already, but a cached or hand-written document might not.
bool isNewerRelease(GitHubRelease release, String installedVersion) {
  if (!release.isFinal) return false;
  final remote = release.version;
  if (remote == null) return false;
  final installed = SemanticVersion.tryParse(installedVersion);
  if (installed == null) return false;
  return remote.compareTo(installed) > 0;
}

String _archFromAssetName(String name) {
  final lower = name.toLowerCase();
  final base = lower.endsWith('.apk')
      ? lower.substring(0, lower.length - '.apk'.length)
      : lower;
  if (base.startsWith(androidAssetPrefix)) {
    return base.substring(androidAssetPrefix.length);
  }
  return 'apk';
}
