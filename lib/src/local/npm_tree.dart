// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The dependencies npm installed for one global `dsh` package.
///
/// DSH boots by resolving and canonicalising the same read-only package tree
/// thousands of times. Under PRoot every one of those lookups is a ptrace
/// round trip, and a plain `npm install -g` nests an exact-pinned dependency
/// in every dependent — the 0.2.2 tree carries 68 copies of zod — so the
/// installed tree is much larger than the code needs.
///
/// This file only reads and rearranges a tree the caller owns: it scans an
/// installed npm prefix, proposes the same top-level hoist that dsh-Go's
/// runtime build does, and removes development metadata (source maps and type
/// declarations) that nothing under `dsh web` reads. It never patches DSH or
/// PRoot and assumes nothing about a DSH version; the runtime runs it after
/// every install and update, against whatever `@latest` produced. The guest
/// npm invocation itself stays in the platform runtime.
///
/// Re-running the diet is safe: a tree that is already slim reports no
/// duplicates and nothing to prune.

/// How many copies of one package make it worth hoisting.
///
/// A package needs a real presence in the tree to pay for the extra npm pass;
/// two copies of a tiny helper are left alone.
const int defaultMinimumCopies = 3;

/// The most package specs one hoist command carries.
///
/// `zod` alone is one spec no matter how many copies it has, so this only
/// bounds unusual trees. It also keeps the shell command comfortably below
/// Android's argument limit.
const int defaultMaximumCandidates = 40;

/// How many extra package copies justify a second npm pass.
///
/// A fresh install already takes minutes under PRoot. Below this the scan is
/// still logged and the development metadata is still pruned, but the tree is
/// left nested instead of risking another long npm run for a tiny gain.
const int defaultMinimumExcessCopies = 8;

/// One pass over an installed npm tree.
final class NpmTreeSnapshot {
  /// Creates a snapshot; ordinary code gets one from [scanNpmTree].
  const NpmTreeSnapshot({
    required this.files,
    required this.packageManifests,
    required this.sourceMaps,
    required this.typeDeclarations,
    required this.packageCopies,
    this.topLevelSpecs = const <String>{},
  });

  /// Regular files below the scanned directory.
  final int files;

  /// `package.json` files that carried a usable name and version.
  final int packageManifests;

  /// Files ending in `.map`.
  final int sourceMaps;

  /// Files ending in `.d.ts`, `.d.mts` or `.d.cts`.
  final int typeDeclarations;

  /// `name@version` → how many directories hold exactly that package.
  final Map<String, int> packageCopies;

  /// Specs that already sit directly under the scanned `node_modules`.
  ///
  /// A top-level copy already satisfies Node's parent lookup, so hoisting it
  /// again would only cost another npm pass. Nested copies of another version
  /// are still candidates.
  final Set<String> topLevelSpecs;

  /// Distinct packages that npm nested more than once.
  int get duplicatePackages =>
      packageCopies.values.where((count) => count > 1).length;

  /// Number of copies that could disappear if one copy of each package won.
  int get excessCopies => packageCopies.values.fold<int>(
    0,
    (sum, count) => sum + (count > 1 ? count - 1 : 0),
  );

  /// The package with the most copies, e.g. `zod@4.6.6 x68`, or null.
  String? get largestDuplicate {
    MapEntry<String, int>? largest;
    for (final entry in packageCopies.entries) {
      if (entry.value <= 1) continue;
      if (largest == null || entry.value > largest.value) largest = entry;
    }
    if (largest == null) return null;
    return '${largest.key} x${largest.value}';
  }
}

/// Counts what is inside [root] without following symlinks.
///
/// A `package.json` only counts when it declares both a name and a version;
/// subpath manifests such as `zod/v4/package.json` are module descriptors,
/// not packages. Names and versions that are not safe to put in a shell
/// command are ignored, because [hoistCandidates] feeds them back to npm.
Future<NpmTreeSnapshot> scanNpmTree(Directory root) async {
  var files = 0;
  var packageManifests = 0;
  var sourceMaps = 0;
  var typeDeclarations = 0;
  final packageCopies = <String, int>{};
  final topLevelSpecs = <String>{};

  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    files++;
    final name = p.basename(entity.path);
    if (name.endsWith('.map')) {
      sourceMaps++;
      continue;
    }
    if (isTypeDeclarationFile(name)) {
      typeDeclarations++;
      continue;
    }
    if (name != 'package.json') continue;
    final spec = await _readPackageSpec(entity);
    if (spec == null) continue;
    packageManifests++;
    packageCopies.update(spec, (count) => count + 1, ifAbsent: () => 1);
    if (_isTopLevelPackage(root, entity.path)) topLevelSpecs.add(spec);
  }

  return NpmTreeSnapshot(
    files: files,
    packageManifests: packageManifests,
    sourceMaps: sourceMaps,
    typeDeclarations: typeDeclarations,
    packageCopies: Map<String, int>.unmodifiable(packageCopies),
    topLevelSpecs: Set<String>.unmodifiable(topLevelSpecs),
  );
}

/// Whether [path] is `<root>/name/package.json` or
/// `<root>/@scope/name/package.json`, i.e. a package directly under the scan
/// root rather than nested in another package's `node_modules`.
bool _isTopLevelPackage(Directory root, String path) {
  final parts = p.split(p.relative(path, from: root.path));
  if (parts.length == 2) return true;
  return parts.length == 3 && parts.first.startsWith('@');
}

/// The packages worth adding to a second global npm install.
///
/// Candidates are the most-nested packages with at least [minimumCopies]
/// copies, at most [maximumCandidates] of them. When several versions of one
/// package qualify, only the most common version is returned: npm can carry
/// one global copy of a name, and the other versions stay nested under their
/// dependents.
///
/// An empty list means either there is no meaningful duplication or the extra
/// pass cannot pay for itself ([minimumExcessCopies]).
List<String> hoistCandidates(
  NpmTreeSnapshot snapshot, {
  int minimumCopies = defaultMinimumCopies,
  int maximumCandidates = defaultMaximumCandidates,
  int minimumExcessCopies = defaultMinimumExcessCopies,
}) {
  if (snapshot.excessCopies < minimumExcessCopies) return const <String>[];
  final bestByPackage = <String, MapEntry<String, int>>{};
  for (final entry in snapshot.packageCopies.entries) {
    if (entry.value < minimumCopies) continue;
    if (snapshot.topLevelSpecs.contains(entry.key)) continue;
    final packageName = _packageName(entry.key);
    final current = bestByPackage[packageName];
    if (current == null || entry.value > current.value) {
      bestByPackage[packageName] = entry;
    }
  }
  final candidates = bestByPackage.values.toList()
    ..sort((a, b) {
      final byCopies = b.value.compareTo(a.value);
      return byCopies != 0 ? byCopies : a.key.compareTo(b.key);
    });
  return <String>[
    for (final entry in candidates.take(maximumCandidates)) entry.key,
  ];
}

/// The name part of a `name@version` spec; the last `@` separates them, which
/// also handles a scoped `@scope/name@version`.
String _packageName(String spec) {
  final separator = spec.lastIndexOf('@');
  return separator <= 0 ? spec : spec.substring(0, separator);
}

/// What one [pruneDevMetadata] pass removed.
final class NpmPruneResult {
  /// Creates a prune result; ordinary code gets one from [pruneDevMetadata].
  const NpmPruneResult({required this.files, required this.bytes});

  /// Development files deleted.
  final int files;

  /// Their size at deletion time.
  final int bytes;
}

/// Deletes source maps and type declarations below [root].
///
/// These are developer aids: a browser only fetches a `.map` when devtools
/// is open, and TypeScript declarations are never read by Node at runtime.
/// Nothing under `dsh web` needs them, but their presence makes the tree
/// larger for every path lookup the boot performs. Symlinks and files that
/// cannot be deleted are left alone; the next pass can try again.
Future<NpmPruneResult> pruneDevMetadata(Directory root) async {
  var files = 0;
  var bytes = 0;
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    if (!name.endsWith('.map') && !isTypeDeclarationFile(name)) continue;
    try {
      final size = await entity.length();
      await entity.delete();
      files++;
      bytes += size;
    } on FileSystemException {
      // Leave it; a file that cannot be deleted is not worth failing a
      // deployment over, and the next diet pass will try again.
    }
  }
  return NpmPruneResult(files: files, bytes: bytes);
}

/// Whether [name] is a TypeScript declaration file in any module form.
bool isTypeDeclarationFile(String name) =>
    name.endsWith('.d.ts') ||
    name.endsWith('.d.mts') ||
    name.endsWith('.d.cts');

/// Whether [name] can be placed unquoted in the guest's npm command.
///
/// The names come from package manifests in an installed tree, not from the
/// app, so they are validated before they are interpolated into the `bash -lc`
/// command that starts npm. npm's own names are lower-case by policy, but
/// legacy packages still ship capitals; both are accepted as long as no shell
/// metacharacter, whitespace or quote can appear.
bool isSafeNpmName(String name) => _npmNamePattern.hasMatch(name);

/// Whether [version] can be placed unquoted in the guest's npm command.
bool isSafeNpmVersion(String version) => _npmVersionPattern.hasMatch(version);

/// The `dsh` entry point a package manifest names, relative to its package
/// directory, or null when the manifest has no safe answer.
///
/// npm writes the launcher as `bin` — a path string for a package whose name
/// matches the command, or a `name → path` map. The Android runtime turns it
/// into `/opt/dsh/bin/dsh`, the same guest path the old global install used,
/// without hardcoding DSH's internal layout. Absolute paths and `..` escapes
/// are rejected because the result is joined into a guest path.
String? dshBinPathFromManifest(Object? decoded) {
  if (decoded is! Map<String, dynamic>) return null;
  final bin = decoded['bin'];
  final Object? candidate;
  if (bin is String) {
    candidate = bin;
  } else if (bin is Map<String, dynamic>) {
    final dsh = bin['dsh'];
    if (dsh is String) {
      candidate = dsh;
    } else if (bin.length == 1) {
      candidate = bin.values.first;
    } else {
      candidate = null;
    }
  } else {
    candidate = null;
  }
  if (candidate is! String) return null;
  return _safeManifestPath(candidate);
}

String? _safeManifestPath(String path) {
  if (path.isEmpty || path.contains('\u0000')) return null;
  final normalized = p.posix.normalize(path.replaceAll('\\', '/'));
  if (normalized == '.' ||
      normalized == '..' ||
      normalized.startsWith('../') ||
      p.posix.isAbsolute(normalized)) {
    return null;
  }
  return normalized.startsWith('./') ? normalized.substring(2) : normalized;
}

final RegExp _npmNamePattern = RegExp(r'^(@[A-Za-z0-9._-]+/)?[A-Za-z0-9._-]+$');
final RegExp _npmVersionPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]*$');

Future<String?> _readPackageSpec(File manifest) async {
  try {
    final Object? decoded = jsonDecode(await manifest.readAsString());
    if (decoded is! Map<String, dynamic>) return null;
    final name = decoded['name'];
    final version = decoded['version'];
    if (name is! String || version is! String) return null;
    if (!isSafeNpmName(name) || !isSafeNpmVersion(version)) return null;
    return '$name@$version';
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// A one-line summary for the deployment log, e.g.
/// `94568 files · 1416 package manifests · 68 duplicated packages (67 extra
/// copies; zod@4.6.6 x68)`.
String describeNpmTree(NpmTreeSnapshot snapshot) {
  final parts = <String>[
    '${snapshot.files} files',
    '${snapshot.packageManifests} package manifests',
  ];
  if (snapshot.excessCopies == 0) {
    parts.add('no duplicate packages');
  } else {
    final largest = snapshot.largestDuplicate;
    parts.add(
      '${snapshot.duplicatePackages} duplicated packages '
      '(${snapshot.excessCopies} extra copies'
      '${largest == null ? '' : '; $largest'})',
    );
  }
  return parts.join(' · ');
}

/// A one-line summary of [result], or null when it removed nothing.
String? describeNpmPrune(NpmPruneResult result) {
  if (result.files == 0) return null;
  final megabytes = result.bytes / (1024 * 1024);
  return 'pruned ${result.files} development files '
      '(${megabytes.toStringAsFixed(1)} MB)';
}
