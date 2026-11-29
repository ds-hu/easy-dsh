// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Android-only mapping behind the local deployment: how the device ABI maps
/// onto the Ubuntu base architecture and the Node.js Linux build.
///
/// The upstream manifests themselves are parsed by `easy_dsh_core`
/// (`parseUbuntuBaseDirectory`, `parseSha256Sums`, `pickLatestLtsNode`,
/// `SemanticVersion`), which stays the single source for release parsing; this
/// file only keeps what is specific to running Ubuntu inside PRoot on Android.
enum UbuntuBaseArch {
  /// 32-bit ARM (`armeabi-v7a` devices). Ubuntu publishes these images, but
  /// Node.js has no 32-bit ARM Linux build since v24, so a DSH install cannot
  /// complete; the runtime explains that instead of downloading.
  armhf('armhf'),

  /// 64-bit ARM (`arm64-v8a`).
  arm64('arm64'),

  /// 64-bit x86 (`x86_64` emulators).
  amd64('amd64');

  const UbuntuBaseArch(this.label);

  /// The name the publishers use in file names.
  final String label;

  /// Resolves an Android ABI (`Build.SUPPORTED_ABIS`) to a base architecture.
  static UbuntuBaseArch? forAbi(String abi) => switch (abi.trim()) {
    'armeabi-v7a' || 'armhf' => UbuntuBaseArch.armhf,
    'arm64-v8a' || 'arm64' || 'aarch64' => UbuntuBaseArch.arm64,
    'x86_64' || 'x64' || 'amd64' => UbuntuBaseArch.amd64,
    _ => null,
  };

  /// The Debian multiarch directory name for this guest (`aarch64-linux-gnu`).
  String get multiarchTriplet => switch (this) {
    UbuntuBaseArch.armhf => 'arm-linux-gnueabihf',
    UbuntuBaseArch.arm64 => 'aarch64-linux-gnu',
    UbuntuBaseArch.amd64 => 'x86_64-linux-gnu',
  };

  /// The Node.js `linux-<arch>` tarball name for this guest, or null when
  /// upstream publishes no build (32-bit ARM since Node.js 24).
  String? get nodeArch => switch (this) {
    UbuntuBaseArch.armhf => null,
    UbuntuBaseArch.arm64 => 'arm64',
    UbuntuBaseArch.amd64 => 'x64',
  };
}

/// A short human size for picker details, e.g. `~30 MB`.
String approximateSize(int bytes) {
  const kib = 1024;
  const mib = kib * 1024;
  const gib = mib * 1024;
  if (bytes >= gib) {
    return '~${(bytes / gib).toStringAsFixed(1)} GB';
  }
  if (bytes >= mib) {
    return '~${(bytes / mib).round()} MB';
  }
  return '~${(bytes / kib).ceil()} KB';
}
