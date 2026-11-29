// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

/// The base every Node.js release artifact lives under.
const String _nodeDistBase = 'https://nodejs.org/dist/';

/// A version the way npm and nodejs.org write them: up to three numeric
/// parts, with an optional prerelease suffix such as `-r0` or `-rc.5`.
///
/// This is deliberately not the full semver grammar. The app only compares
/// installed versions against the registry's `latest` tag and the portable
/// Node build's minimum, so build metadata and ranges are not understood;
/// a range string such as `>=24.9.0` parses to null.
final class SemanticVersion implements Comparable<SemanticVersion> {
  /// Creates a version. [minor] and [patch] default to zero and
  /// [prerelease] to a release.
  const SemanticVersion({
    required this.major,
    this.minor = 0,
    this.patch = 0,
    this.prerelease = const <String>[],
  });

  /// Reads [input], allowing a leading `v` (`v26.13.1`).
  ///
  /// Throws [FormatException] when it is not a version this class compares.
  factory SemanticVersion.parse(String input) {
    final version = SemanticVersion.tryParse(input);
    if (version == null) {
      throw FormatException('not a semantic version: $input');
    }
    return version;
  }

  /// Like [SemanticVersion.parse], but returns null instead of throwing.
  static SemanticVersion? tryParse(String input) {
    var text = input.trim();
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1);
    }
    final match = RegExp(
      r'^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z][0-9A-Za-z.-]*))?$',
    ).firstMatch(text);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minorText = match.group(2);
    final patchText = match.group(3);
    final minor = minorText == null ? 0 : int.tryParse(minorText);
    final patch = patchText == null ? 0 : int.tryParse(patchText);
    if (major == null || minor == null || patch == null) return null;
    final prereleaseText = match.group(4);
    final prerelease = prereleaseText == null
        ? const <String>[]
        : List<String>.unmodifiable(prereleaseText.split(RegExp('[.-]')));
    if (prerelease.any((segment) => segment.isEmpty)) return null;
    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      prerelease: prerelease,
    );
  }

  /// The numeric major part.
  final int major;

  /// The numeric minor part.
  final int minor;

  /// The numeric patch part.
  final int patch;

  /// The prerelease segments, empty for a final release. `0.2.2-rc.5` has
  /// the segments `rc` and `5`.
  final List<String> prerelease;

  /// Whether this is a prerelease, which sorts below the same final version.
  bool get isPrerelease => prerelease.isNotEmpty;

  /// Whether this version is greater than or equal to [other], the `>=` check
  /// the update logic needs.
  bool atLeast(SemanticVersion other) => compareTo(other) >= 0;

  @override
  int compareTo(SemanticVersion other) {
    var difference = major.compareTo(other.major);
    if (difference != 0) return difference;
    difference = minor.compareTo(other.minor);
    if (difference != 0) return difference;
    difference = patch.compareTo(other.patch);
    if (difference != 0) return difference;
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final shared = prerelease.length < other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
    for (var index = 0; index < shared; index++) {
      difference = _compareSegment(prerelease[index], other.prerelease[index]);
      if (difference != 0) return difference;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SemanticVersion) return false;
    if (major != other.major || minor != other.minor || patch != other.patch) {
      return false;
    }
    if (prerelease.length != other.prerelease.length) return false;
    for (var index = 0; index < prerelease.length; index++) {
      if (prerelease[index] != other.prerelease[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(prerelease));

  @override
  String toString() {
    final base = '$major.$minor.$patch';
    return prerelease.isEmpty ? base : '$base-${prerelease.join('.')}';
  }
}

int _compareSegment(String left, String right) {
  final leftNumber = int.tryParse(left);
  final rightNumber = int.tryParse(right);
  if (leftNumber != null && rightNumber != null) {
    return leftNumber.compareTo(rightNumber);
  }
  return left.compareTo(right);
}

/// One published Node.js build, resolved to this platform's archive.
final class NodeRelease {
  /// Creates a release.
  const NodeRelease({
    required this.version,
    required this.lts,
    required this.platform,
    required this.arch,
    required this.download,
    required this.checksums,
    required this.zip,
  });

  /// The release version as nodejs.org writes it, such as `v26.13.1`.
  final String version;

  /// The LTS codename (`Jod`, `Krypton`), or the empty string for a current
  /// release that is not LTS.
  final String lts;

  /// The normalized platform this archive is for: `linux`, `darwin` or
  /// `win`.
  final String platform;

  /// The normalized architecture: `x64`, `arm64` or `armv7l`.
  final String arch;

  /// The archive to download.
  final Uri download;

  /// The `SHASUMS256.txt` that lists the archive's digest.
  final Uri checksums;

  /// Whether [download] is a Windows `.zip` rather than a Unix `.tar.gz`.
  final bool zip;
}

/// The nodejs.org file key and archive suffix for one platform and
/// architecture, or null when Node.js publishes no such build.
final class _NodeTarget {
  const _NodeTarget({
    required this.file,
    required this.suffix,
    required this.zip,
  });

  final String file;
  final String suffix;
  final bool zip;
}

_NodeTarget? _nodeTarget(String platform, String arch) =>
    switch ((platform, arch)) {
      ('linux', 'x64') => const _NodeTarget(
        file: 'linux-x64',
        suffix: 'linux-x64',
        zip: false,
      ),
      ('linux', 'arm64') => const _NodeTarget(
        file: 'linux-arm64',
        suffix: 'linux-arm64',
        zip: false,
      ),
      ('linux', 'armv7l') => const _NodeTarget(
        file: 'linux-armv7l',
        suffix: 'linux-armv7l',
        zip: false,
      ),
      ('darwin', 'x64') => const _NodeTarget(
        file: 'osx-x64-tar',
        suffix: 'darwin-x64',
        zip: false,
      ),
      ('darwin', 'arm64') => const _NodeTarget(
        file: 'osx-arm64-tar',
        suffix: 'darwin-arm64',
        zip: false,
      ),
      ('win', 'x64') => const _NodeTarget(
        file: 'win-x64-zip',
        suffix: 'win-x64',
        zip: true,
      ),
      ('win', 'arm64') => const _NodeTarget(
        file: 'win-arm64-zip',
        suffix: 'win-arm64',
        zip: true,
      ),
      _ => null,
    };

/// Picks the newest LTS Node.js release for [platform] and [arch] out of
/// nodejs.org's `dist/index.json`.
///
/// Entries are newest first; an entry counts as LTS when its `lts` field is a
/// codename rather than `false`. Returns null for an unreadable index, an
/// architecture Node.js does not publish, or an index with no usable LTS
/// line.
NodeRelease? pickLatestLtsNode(
  String indexJson, {
  required String platform,
  required String arch,
}) => _pickNode(indexJson, platform: platform, arch: arch, ltsOnly: true);

/// Picks the newest Node.js release for [platform] and [arch] out of
/// nodejs.org's `dist/index.json`, LTS or not.
///
/// Returns null for an unreadable index or an architecture Node.js does not
/// publish.
NodeRelease? pickLatestNode(
  String indexJson, {
  required String platform,
  required String arch,
}) => _pickNode(indexJson, platform: platform, arch: arch, ltsOnly: false);

NodeRelease? _pickNode(
  String indexJson, {
  required String platform,
  required String arch,
  required bool ltsOnly,
}) {
  final target = _nodeTarget(platform, arch);
  if (target == null) return null;
  final entries = _indexEntries(indexJson);
  if (entries == null) return null;
  for (final entry in entries) {
    final ltsValue = entry['lts'];
    if (ltsOnly && ltsValue is! String) continue;
    final version = entry['version'];
    if (version is! String || version.isEmpty) continue;
    final files = entry['files'];
    if (files is List<Object?> && !files.contains(target.file)) continue;
    final extension = target.zip ? 'zip' : 'tar.gz';
    return NodeRelease(
      version: version,
      lts: ltsValue is String ? ltsValue : '',
      platform: platform,
      arch: arch,
      download: Uri.parse(
        '$_nodeDistBase$version/node-$version-${target.suffix}.$extension',
      ),
      checksums: Uri.parse('$_nodeDistBase$version/SHASUMS256.txt'),
      zip: target.zip,
    );
  }
  return null;
}

List<Map<String, Object?>>? _indexEntries(String indexJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(indexJson);
  } on FormatException {
    return null;
  }
  if (decoded is! List<Object?>) return null;
  return [
    for (final entry in decoded)
      if (entry is Map<String, Object?>) entry,
  ];
}

/// Whether [version] meets the portable Node.js minimum, `24.9.0` by default.
///
/// Accepts the `v` prefix nodejs.org prints. Unparseable versions are not
/// usable.
bool nodeVersionIsUsable(String version, {String minimum = '24.9.0'}) {
  final installed = SemanticVersion.tryParse(version);
  final required = SemanticVersion.tryParse(minimum);
  if (installed == null || required == null) return false;
  return installed.atLeast(required);
}

/// What npm's registry says about `@deepseek-ai/dsh` right now.
final class DshRelease {
  /// Creates a release snapshot.
  const DshRelease({required this.latest, required this.distTags});

  /// The version npm's `latest` tag points at.
  final String latest;

  /// Every dist-tag, such as `next` or `beta`, mapped to its version.
  final Map<String, String> distTags;
}

/// Reads the `dist-tags` of an npm registry document.
///
/// Throws [FormatException] when the document is not JSON or has no usable
/// `latest` tag.
DshRelease parseDshRegistry(String registryJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(registryJson);
  } on FormatException catch (error) {
    throw FormatException(
      'the npm registry document is not JSON: '
      '${error.message}',
    );
  }
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('the npm registry document must be an object');
  }
  final tags = <String, String>{};
  final rawTags = decoded['dist-tags'];
  if (rawTags is Map<String, Object?>) {
    for (final entry in rawTags.entries) {
      final value = entry.value;
      if (value is String && value.trim().isNotEmpty) {
        tags[entry.key] = value.trim();
      }
    }
  }
  final latest = tags['latest'];
  if (latest == null || latest.isEmpty) {
    throw const FormatException(
      'the npm registry document has no "latest" dist-tag',
    );
  }
  return DshRelease(latest: latest, distTags: Map.unmodifiable(tags));
}

/// Whether the installed DSH package should be updated.
final class DshUpdate {
  /// Creates an update decision.
  const DshUpdate({this.installed, this.latest});

  /// The installed version, when one was detected.
  final String? installed;

  /// The version npm's `latest` tag points at, when it was read.
  final String? latest;

  /// Whether updating makes sense: there is a target and the installed
  /// version is older than it (or nothing is installed yet).
  bool get available {
    final latestText = latest?.trim() ?? '';
    if (latestText.isEmpty) return false;
    final installedText = installed?.trim() ?? '';
    if (installedText.isEmpty) return true;
    final current = SemanticVersion.tryParse(installedText);
    final target = SemanticVersion.tryParse(latestText);
    if (current != null && target != null) return !current.atLeast(target);
    return installedText != latestText;
  }

  @override
  String toString() =>
      'DshUpdate(${installed ?? 'not installed'} → ${latest ?? 'unknown'}, '
      'available: $available)';
}

/// Compares [installed] with [latest] and decides whether to offer an update.
DshUpdate checkDshUpdate({String? installed, required String latest}) =>
    DshUpdate(installed: installed, latest: latest);

/// Reads the minimum Node.js version out of an npm registry document.
///
/// [version] picks the version manifest to inspect (defaulting to the
/// `latest` dist-tag); its `engines.node` is a range such as `>=24.9.0`, and
/// the first `x.y.z` in it is returned. Returns null when the document, the
/// manifest or the engine range cannot be read.
String? minimumNodeFromRegistry(String registryJson, {String? version}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(registryJson);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?>) return null;
  final versions = decoded['versions'];
  if (versions is! Map<String, Object?>) return null;
  final chosen = version == null ? _latestFromTags(decoded) : version.trim();
  if (chosen == null || chosen.isEmpty) return null;
  final manifest =
      versions[chosen] ??
      (chosen.startsWith('v') ? versions[chosen.substring(1)] : null) ??
      versions['v$chosen'];
  if (manifest is! Map<String, Object?>) return null;
  final engines = manifest['engines'];
  if (engines is! Map<String, Object?>) return null;
  final node = engines['node'];
  if (node is! String) return null;
  return RegExp(r'\d+\.\d+\.\d+').firstMatch(node)?.group(0);
}

String? _latestFromTags(Map<String, Object?> document) {
  final tags = document['dist-tags'];
  if (tags is! Map<String, Object?>) return null;
  final latest = tags['latest'];
  return latest is String ? latest.trim() : null;
}

/// Whether [installed] is at least [latest], comparing versions rather than
/// strings. Unparseable versions are never at least anything.
bool dshVersionAtLeast(String installed, String latest) {
  final current = SemanticVersion.tryParse(installed);
  final target = SemanticVersion.tryParse(latest);
  if (current == null || target == null) return false;
  return current.atLeast(target);
}
