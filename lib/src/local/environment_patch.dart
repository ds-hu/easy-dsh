// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// Host-side preparation of an extracted Ubuntu rootfs before the guest runs.
//
// The archive a phone downloads is made for cloud servers, not for PRoot on
// Android: its resolver points at a stub that does not exist inside the guest,
// its apt sources name the official archive (unreachable or slow from parts of
// the world), and it may lack the Android supplementary groups a network
// process needs. Cuplivo's `RootfsPatcher` fixes exactly these files on the
// native side; here the same edits happen in Dart, before the archive is
// swapped into place, so a failed patch never replaces a working environment.
// Nothing in the guest network configuration is guessed at runtime: the phone's
// own resolution is consulted first, then public resolvers are appended.

import 'dart:io';

import 'package:path/path.dart' as p;

/// Android's network groups: `inet` (3003) and `everybody` (9997).
///
/// PRoot runs guest processes with the app's uid but a login-ish process may
/// rebuild its supplementary groups from the guest's `/etc/group`; listing the
/// Android groups there keeps network syscalls allowed for those processes.
const List<int> androidNetworkGids = <int>[3003, 9997];

/// The name the guest knows itself by; only used for `/etc/hostname` and a
/// `/etc/hosts` alias, so a loopback name lookup never stalls apt.
const String guestHostname = 'easy-dsh';

/// Result of [patchGuestEnvironment], worth logging in the deploy console.
final class GuestPatch {
  /// Creates the result.
  const GuestPatch({
    required this.codename,
    required this.versionId,
    required this.aptMirror,
    required this.dnsServers,
  });

  /// The Ubuntu codename read from `/etc/os-release`, if the image names it.
  final String? codename;

  /// The Ubuntu version id (`24.04`), if the image names it.
  final String? versionId;

  /// The apt mirror written into the sources, or null when unchanged.
  final Uri? aptMirror;

  /// The resolver addresses written into `/etc/resolv.conf`.
  final List<String> dnsServers;
}

/// Patches [rootfs] so apt and npm can reach the network from inside PRoot.
///
/// [aptMirror] is chosen by the caller (it needs a network probe); when it is
/// null the existing apt sources are preserved and only the resolver, hosts
/// file and group table are repaired. All edits are idempotent.
Future<GuestPatch> patchGuestEnvironment(
  Directory rootfs, {
  required List<String> dnsServers,
  Uri? aptMirror,
  String hostname = guestHostname,
  List<int> gids = androidNetworkGids,
}) async {
  final root = Directory(await rootfs.resolveSymbolicLinks());
  final codename =
      await _osReleaseField(root, 'VERSION_CODENAME') ??
      await _osReleaseField(root, 'UBUNTU_CODENAME');
  final versionId = await _osReleaseField(root, 'VERSION_ID');
  final servers = _cleanDnsServers(dnsServers);

  await _writeResolver(root, servers);
  await _writeHosts(root, hostname);
  await _writeHostname(root, hostname);
  await _writeLocale(root);
  await _writeAptSources(root, aptMirror: aptMirror, codename: codename);
  await _writeAptConfig(root);
  await _writeGroups(root, gids);
  for (final name in <String>['tmp', 'var/tmp', 'root']) {
    await _safeDirectory(root, name);
  }

  return GuestPatch(
    codename: codename,
    versionId: versionId,
    aptMirror: aptMirror,
    dnsServers: servers,
  );
}

/// The values written into `/etc/resolv.conf`, in resolution order.
///
/// The first three entries are the ones a mainland-China device can rely on
/// (AliDNS, DNSPod, 114DNS); the global resolvers follow as a fallback for
/// networks that block or rate-limit the Chinese ones. Duplicates are removed
/// and empty values are ignored.
List<String> guestDnsServers({List<String> systemServers = const []}) {
  final servers = <String>[];
  for (final server in <String>[
    ...systemServers,
    '223.5.5.5',
    '119.29.29.29',
    '114.114.114.114',
    '1.1.1.1',
    '8.8.8.8',
  ]) {
    final value = server.trim();
    if (value.isEmpty || servers.contains(value)) continue;
    if (!_looksLikeAddress(value)) continue;
    if (value.startsWith('127.') || value == '::1') continue;
    servers.add(value);
  }
  return List<String>.unmodifiable(servers.take(6));
}

/// The Ubuntu codename of an extracted [rootfs] (`noble`), or null.
Future<String?> ubuntuCodename(Directory rootfs) async {
  final value = await _osReleaseField(rootfs, 'VERSION_CODENAME');
  if (value != null && value.isNotEmpty) return value;
  return _osReleaseField(rootfs, 'UBUNTU_CODENAME');
}

/// The Ubuntu version id of an extracted [rootfs] (`24.04`), or null.
Future<String?> ubuntuVersionId(Directory rootfs) =>
    _osReleaseField(rootfs, 'VERSION_ID');

/// Reads one field from the guest's `/etc/os-release`.
///
/// Returns null when the file is missing, the key is absent, or the line is
/// malformed. Values may be quoted with single or double quotes.
Future<String?> _osReleaseField(Directory rootfs, String key) async {
  final file = File(p.join(rootfs.path, 'etc', 'os-release'));
  try {
    final lines = await file.readAsLines();
    for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('$key=')) continue;
      var value = trimmed.substring(key.length + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      return value.isEmpty ? null : value;
    }
  } on Object {
    return null;
  }
  return null;
}

Future<void> _writeResolver(Directory rootfs, List<String> servers) async {
  final file = await _fileAt(rootfs, 'etc/resolv.conf');
  final content = StringBuffer();
  for (final server in servers) {
    content.writeln('nameserver $server');
  }
  content.writeln('options edns0 trust-ad');
  await file.writeAsString(content.toString(), flush: true);
}

Future<void> _writeHosts(Directory rootfs, String hostname) async {
  final file = await _fileAt(rootfs, 'etc/hosts');
  final current = await _readOrEmpty(file);
  final lines = current.split('\n');
  bool hasLoopback(String address) => lines.any((line) {
    final parts = line.split('#').first.trim().split(RegExp(r'\s+'));
    return parts.isNotEmpty &&
        parts.first == address &&
        parts.skip(1).contains('localhost');
  });
  bool hasHostName(String address, String name) => lines.any((line) {
    final parts = line.split('#').first.trim().split(RegExp(r'\s+'));
    return parts.isNotEmpty &&
        parts.first == address &&
        parts.skip(1).contains(name);
  });
  final buffer = StringBuffer(current);
  if (current.isNotEmpty && !current.endsWith('\n')) buffer.writeln();
  if (!hasLoopback('127.0.0.1')) {
    buffer.writeln('127.0.0.1 localhost $hostname'.trimRight());
  } else if (!hasHostName('127.0.0.1', hostname)) {
    // Ubuntu's base image already has a loopback line. Without the hostname
    // alias `sudo` and some npm lifecycle scripts cannot resolve the machine.
    buffer.writeln('127.0.0.1 $hostname');
  }
  if (!hasLoopback('::1')) {
    buffer.writeln('::1 localhost ip6-localhost ip6-loopback');
  }
  final text = buffer.toString();
  if (text == current) return;
  await file.parent.create(recursive: true);
  await file.writeAsString(text, flush: true);
}

Future<void> _writeHostname(Directory rootfs, String hostname) async {
  final file = await _fileAt(rootfs, 'etc/hostname');
  await file.writeAsString('$hostname\n', flush: true);
}

Future<void> _writeLocale(Directory rootfs) async {
  final file = await _fileAt(rootfs, 'etc/default/locale');
  final current = await _readOrEmpty(file);
  if (current.split('\n').any((line) => line.trim().startsWith('LANG='))) {
    return;
  }
  await file.parent.create(recursive: true);
  final separator = current.isEmpty || current.endsWith('\n') ? '' : '\n';
  await file.writeAsString(
    '$current$separator'
    'LANG=C.UTF-8\n',
    flush: true,
  );
}

Future<void> _writeAptSources(
  Directory rootfs, {
  required Uri? aptMirror,
  required String? codename,
}) async {
  final mirror = aptMirror;
  if (mirror == null || codename == null || codename.isEmpty) return;
  // The deb822 format is understood by apt 2.4 (Ubuntu 22.04) and later, so
  // one writer covers every series this app offers. The legacy file is kept
  // as a backup and neutralised: leaving its old archive lines active would
  // make apt fetch the same index from two hosts.
  final legacy = await _fileAt(rootfs, 'etc/apt/sources.list');
  final legacyText = await _readOrEmpty(legacy);
  if (!legacyText.contains('easy-dsh')) {
    if (legacyText.trim().isNotEmpty) {
      final backup = File('${legacy.path}.easy-dsh-bak');
      if (!await backup.exists()) await backup.writeAsString(legacyText);
    }
    await legacy.writeAsString(
      "# Replaced by sources.list.d/ubuntu.sources (Easy DSH local environment).\n",
      flush: true,
    );
  }

  final sources = await _fileAt(
    rootfs,
    'etc/apt/sources.list.d/ubuntu.sources',
  );
  final previous = await _readOrEmpty(sources);
  if (!await File('${sources.path}.easy-dsh-bak').exists() &&
      previous.trim().isNotEmpty) {
    await File('${sources.path}.easy-dsh-bak')
        .writeAsString(previous, flush: true);
  }
  final base = mirror.toString().replaceFirst(RegExp(r'/+$'), '');
  final content = StringBuffer()
    ..writeln('Types: deb')
    ..writeln('URIs: $base')
    ..writeln('Suites: $codename $codename-updates $codename-backports')
    ..writeln('Components: main restricted universe multiverse')
    ..writeln('Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg')
    ..writeln()
    ..writeln('Types: deb')
    ..writeln('URIs: $base')
    ..writeln('Suites: $codename-security')
    ..writeln('Components: main restricted universe multiverse')
    ..writeln('Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg');
  await sources.writeAsString(content.toString(), flush: true);
}

Future<void> _writeAptConfig(Directory rootfs) async {
  final file = await _fileAt(rootfs, 'etc/apt/apt.conf.d/99-easy-dsh');
  await file.writeAsString(
    '// Added by Easy DSH for the local Android environment.\n'
    'Acquire::ForceIPv4 "true";\n'
    'Acquire::http::Timeout "30";\n'
    'Acquire::https::Timeout "30";\n'
    'Acquire::Retries "2";\n'
    'DPkg::Lock::Timeout "60";\n',
    flush: true,
  );
}

Future<void> _writeGroups(Directory rootfs, List<int> gids) async {
  final file = await _fileAt(rootfs, 'etc/group');
  final current = await _readOrEmpty(file);
  final lines = current.split('\n');
  final existingIds = <int>{};
  for (final line in lines) {
    final fields = line.split(':');
    if (fields.length < 3) continue;
    final id = int.tryParse(fields[2]);
    if (id != null) existingIds.add(id);
  }
  final additions = <String>[
    for (final gid in gids)
      if (gid > 0 && !existingIds.contains(gid)) 'android_gid_$gid:x:$gid:',
  ];
  if (additions.isEmpty) return;
  final buffer = StringBuffer(current);
  if (current.isNotEmpty && !current.endsWith('\n')) buffer.writeln();
  for (final line in additions) {
    buffer.writeln(line);
  }
  await file.parent.create(recursive: true);
  await file.writeAsString(buffer.toString(), flush: true);
}

/// Writes [relative] after removing a symlink or directory at that path.
///
/// Tar archives may contain `/etc/resolv.conf` as a symlink (cloud images
/// point it at systemd-resolved); writing through it would modify the host or
/// fail. Only the link itself is removed, and the parent directory is checked
/// to stay inside [rootfs].
Future<File> _fileAt(Directory rootfs, String relative) async {
  final path = p.join(rootfs.path, relative);
  await _ensureInside(rootfs, path);
  final parent = Directory(p.dirname(path));
  await parent.create(recursive: true);
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.link) {
    await Link(path).delete();
  } else if (type == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  }
  return File(path);
}

Future<void> _safeDirectory(Directory rootfs, String relative) async {
  final path = p.join(rootfs.path, relative);
  await _ensureInside(rootfs, path);
  await Directory(path).create(recursive: true);
  // Recheck after creation: an existing symlink at the target itself would
  // have been followed by create.
  final canonicalRoot = await rootfs.resolveSymbolicLinks();
  final canonicalTarget = await Directory(path).resolveSymbolicLinks();
  if (canonicalTarget != canonicalRoot &&
      !p.isWithin(canonicalRoot, canonicalTarget)) {
    throw FileSystemException(
      'refusing to create outside the rootfs: $relative',
      path,
    );
  }
}

/// Checks that [path] (which need not exist yet) cannot resolve outside
/// [rootfs].
///
/// The deepest existing ancestor is resolved before anything is created, so a
/// symlinked directory inside the archive cannot redirect a write outside the
/// guest tree. Callers create the path only after this check passes.
Future<void> _ensureInside(Directory rootfs, String path) async {
  var existing = Directory(p.dirname(path));
  while (!await existing.exists()) {
    final parent = existing.parent;
    if (parent.path == existing.path) break;
    existing = parent;
  }
  final canonicalRoot = await rootfs.resolveSymbolicLinks();
  final canonicalAncestor = await existing.resolveSymbolicLinks();
  if (canonicalAncestor != canonicalRoot &&
      !p.isWithin(canonicalRoot, canonicalAncestor)) {
    throw FileSystemException('refusing to write outside the rootfs', path);
  }
}

Future<String> _readOrEmpty(File file) async {
  try {
    return await file.readAsString();
  } on FileSystemException {
    return '';
  }
}

List<String> _cleanDnsServers(List<String> servers) {
  final cleaned = <String>[];
  for (final server in servers) {
    final value = server.trim();
    if (!_looksLikeAddress(value)) continue;
    if (cleaned.contains(value)) continue;
    cleaned.add(value);
  }
  return List<String>.unmodifiable(cleaned);
}

bool _looksLikeAddress(String value) {
  if (value.isEmpty) return false;
  if (value.contains(':')) {
    return RegExp(r'^[0-9a-fA-F:]+$').hasMatch(value) && value.contains(':');
  }
  final parts = value.split('.');
  if (parts.length != 4) return false;
  return parts.every((part) {
    final number = int.tryParse(part);
    return number != null && number >= 0 && number <= 255;
  });
}
