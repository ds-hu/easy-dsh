// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// The repository the app updates from.
const String releasesRepository = 'https://github.com/ds-hu/easy-dsh';

/// The human-readable list of every release.
const String releasesPageUrl = '$releasesRepository/releases';

/// GitHub's document for the newest release of [releasesRepository].
const String latestReleaseApiUrl =
    'https://api.github.com/repos/ds-hu/easy-dsh/releases/latest';

/// One file attached to a GitHub release, such as a split APK.
final class ReleaseAsset {
  /// Creates an asset.
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  /// The file name GitHub attached it under, e.g.
  /// `easy-dsh-android-arm64.apk`.
  final String name;

  /// The direct download URL, usually a `github.com/.../releases/download/`
  /// link that redirects to the asset's storage.
  final Uri downloadUrl;

  /// The size in bytes GitHub reports, or 0 when it was not in the document.
  final int size;

  /// Whether this asset looks like an Android package.
  bool get isApk => name.toLowerCase().endsWith('.apk');
}

/// One GitHub release, read from the `releases/latest` endpoint.
final class GitHubRelease {
  /// Creates a release snapshot.
  const GitHubRelease({
    required this.tag,
    required this.version,
    required this.title,
    required this.notes,
    required this.publishedAt,
    required this.pageUrl,
    required this.assets,
    required this.draft,
    required this.prerelease,
  });

  /// The git tag verbatim, e.g. `v0.2.2`.
  final String tag;

  /// The tag read as a version, or null when the tag is not `vX.Y.Z`.
  final SemanticVersion? version;

  /// The release title GitHub shows, possibly empty.
  final String title;

  /// The release notes (`body`), trimmed, possibly empty.
  final String notes;

  /// When GitHub published the release, when the document says.
  final DateTime? publishedAt;

  /// The release page a browser opens.
  final Uri pageUrl;

  /// The attached files, in the order GitHub lists them.
  final List<ReleaseAsset> assets;

  /// Whether GitHub still marks the release as a draft.
  final bool draft;

  /// Whether GitHub marks the release as a prerelease.
  final bool prerelease;

  /// The version to show the user: the parsed version, or the raw tag when it
  /// cannot be parsed.
  String get versionLabel => version?.toString() ?? tag;

  /// Whether this is a final release the app may offer.
  ///
  /// A tag that does not parse as a version is not final: the app could not
  /// compare it, so it must not claim the user is behind.
  bool get isFinal {
    final parsed = version;
    return !draft && !prerelease && parsed != null && !parsed.isPrerelease;
  }

  /// The asset named [name], or null when the release has no such file.
  ReleaseAsset? assetNamed(String name) {
    for (final asset in assets) {
      if (asset.name == name) return asset;
    }
    return null;
  }
}

/// Reads GitHub's `releases/latest` document.
///
/// Throws [FormatException] when [document] is not JSON, is not a release
/// object, or has no usable `tag_name`; a release without a tag cannot be
/// compared or linked. Malformed `assets` entries are skipped instead of
/// failing the whole check.
GitHubRelease parseLatestRelease(String document) {
  final Object? decoded;
  try {
    decoded = jsonDecode(document);
  } on FormatException catch (error) {
    throw FormatException('the release document is not JSON: ${error.message}');
  }
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('the release document must be an object');
  }
  final tag = _stringField(decoded, 'tag_name')?.trim() ?? '';
  if (tag.isEmpty) {
    throw const FormatException('the release document has no "tag_name"');
  }
  return GitHubRelease(
    tag: tag,
    version: SemanticVersion.tryParse(tag),
    title: _stringField(decoded, 'name')?.trim() ?? '',
    notes: _stringField(decoded, 'body')?.trim() ?? '',
    publishedAt: _dateField(decoded['published_at']),
    pageUrl:
        _urlField(decoded['html_url']) ??
        Uri.parse('$releasesPageUrl/tag/$tag'),
    assets: _readAssets(decoded['assets']),
    draft: decoded['draft'] == true,
    prerelease: decoded['prerelease'] == true,
  );
}

/// [notes] cut down to something the Settings page can show without a wall of
/// release text: at most [maximumLines] lines and [maximumCharacters]
/// characters, ending in one ellipsis when anything was dropped.
String releaseNotesSummary(
  String notes, {
  int maximumLines = 6,
  int maximumCharacters = 480,
}) {
  final trimmed = notes.trim();
  if (trimmed.isEmpty) return '';
  var summary = trimmed;
  final lines = summary.split('\n');
  if (lines.length > maximumLines) {
    summary = lines.take(maximumLines).join('\n');
  }
  if (summary.length > maximumCharacters) {
    summary = summary.substring(0, maximumCharacters);
  }
  summary = summary.trimRight();
  return summary == trimmed ? summary : '$summary…';
}

String? _stringField(Map<String, Object?> document, String key) {
  final value = document[key];
  return value is String ? value : null;
}

Uri? _urlField(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  return uri != null && uri.hasScheme ? uri : null;
}

DateTime? _dateField(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value);
}

List<ReleaseAsset> _readAssets(Object? value) {
  if (value is! List<Object?>) return const <ReleaseAsset>[];
  final assets = <ReleaseAsset>[];
  for (final entry in value) {
    if (entry is! Map<String, Object?>) continue;
    final name = _stringField(entry, 'name')?.trim() ?? '';
    final download = _urlField(entry['browser_download_url']);
    if (name.isEmpty || download == null) continue;
    final size = entry['size'];
    assets.add(
      ReleaseAsset(
        name: name,
        downloadUrl: download,
        size: size is int && size > 0 ? size : 0,
      ),
    );
  }
  return List<ReleaseAsset>.unmodifiable(assets);
}
