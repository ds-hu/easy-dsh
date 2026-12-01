// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;

import 'runtime.dart';

/// The file manager over one directory on the device.
///
/// Both the desktop runtime (`<app support>/local-dsh/home`) and Android
/// (`<rootfs>/root`, i.e. the guest's `/root`) use this: [guestRoot] is the
/// sandbox path the UI shows, and every path it sends is translated and
/// checked against it, so a `..` or a symlink can never escape.
final class DirectoryFileSystem implements LocalFileSystem {
  /// Creates a file system rooted at [root] shown as [guestRoot].
  DirectoryFileSystem({required this.root, required this.guestRoot});

  /// The directory on the device that holds the sandbox home.
  final Directory root;

  /// The absolute path the UI and DSH see, e.g. `/root`.
  final String guestRoot;

  String get _rootName => p.normalize(root.absolute.path);

  @override
  Future<List<LocalFileEntry>> list(String path) async {
    final directory = Directory(await _resolve(path));
    if (!await directory.exists()) {
      throw FileSystemException('not a directory', path);
    }
    // The sandbox root may itself sit behind a symlink (macOS /var), and the
    // directory handed to `list` is the resolved one; translate entries
    // against the resolved root so the guest path stays `/root/...`.
    final rootReal = await root.resolveSymbolicLinks();
    final entries = <LocalFileEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.isEmpty) continue;
      final stat = await entity.stat();
      entries.add(
        LocalFileEntry(
          name: name,
          path: _guestOf(entity.path, rootReal),
          isDirectory: stat.type == FileSystemEntityType.directory,
          size: stat.type == FileSystemEntityType.directory ? 0 : stat.size,
          modified: stat.modified,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  @override
  Future<String> readText(String path) async {
    final file = File(await _resolve(path));
    if (!await file.exists()) throw FileSystemException('no such file', path);
    final length = await file.length();
    if (length > 2 * 1024 * 1024) {
      throw LocalFileException(LocalFileProblem.tooLarge, path);
    }
    try {
      return await file.readAsString();
    } on FormatException {
      throw LocalFileException(LocalFileProblem.notText, path);
    }
  }

  @override
  Future<void> writeText(String path, String contents) async {
    final file = File(await _resolve(path, mustExist: false));
    await file.parent.create(recursive: true);
    await file.writeAsString(contents, flush: true);
  }

  @override
  Future<void> createDirectory(String path) async {
    await Directory(await _resolve(path, mustExist: false)).create();
  }

  @override
  Future<void> rename(String from, String to) async {
    final source = await _resolve(from);
    final target = await _resolve(to, mustExist: false);
    if (source == target) return;
    if (await FileSystemEntity.type(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException('a file with that name already exists', to);
    }
    await Directory(p.dirname(target)).create(recursive: true);
    if (await FileSystemEntity.isDirectory(source)) {
      await Directory(source).rename(target);
    } else {
      await File(source).rename(target);
    }
  }

  @override
  Future<void> delete(String path) async {
    final target = await _resolve(path);
    if (p.normalize(target) == await root.resolveSymbolicLinks()) {
      throw FileSystemException('the sandbox itself cannot be deleted', path);
    }
    if (await FileSystemEntity.isDirectory(target)) {
      await Directory(target).delete(recursive: true);
    } else if (await FileSystemEntity.type(target, followLinks: false) ==
        FileSystemEntityType.link) {
      await Link(target).delete();
    } else {
      await File(target).delete();
    }
  }

  @override
  Future<void> importFile(File source, String directory) async {
    final folder = await _resolve(directory);
    final name = p.basename(source.path);
    if (name.isEmpty || name == '.' || name == '..') {
      throw FileSystemException('that file has no usable name', name);
    }
    final target = p.join(folder, name);
    final rootReal = await root.resolveSymbolicLinks();
    if (target != rootReal && !p.isWithin(rootReal, target)) {
      throw FileSystemException('that name would leave the sandbox', name);
    }
    await Directory(folder).create(recursive: true);
    // Never write through an existing symlink: an upload onto a link inside
    // the sandbox could otherwise replace a file somewhere else on the device.
    final existingType = await FileSystemEntity.type(
      target,
      followLinks: false,
    );
    if (existingType == FileSystemEntityType.link) {
      await Link(target).delete();
    } else if (existingType == FileSystemEntityType.directory) {
      throw FileSystemException('a folder with that name already exists', name);
    }
    await source.copy(target);
  }

  /// Translates a guest path to a host path and refuses anything outside the
  /// sandbox, including any parent directory whose symlink target leaves it.
  ///
  /// [FileSystemEntity.resolveSymbolicLinks] resolves every component, so a
  /// path like `/root/link/passwd`, where `link` is a symlink to `/`, is
  /// refused even though only the final component is checked lexically.
  Future<String> _resolve(String guestPath, {bool mustExist = true}) async {
    final normalized = _normalize(guestPath);
    if (normalized == null) {
      throw FileSystemException('not an absolute sandbox path', guestPath);
    }
    final relative = normalized == guestRoot
        ? ''
        : normalized.substring(guestRoot.length + 1);
    final candidate = p.normalize(p.join(_rootName, relative));
    if (candidate != _rootName && !p.isWithin(_rootName, candidate)) {
      throw FileSystemException('path leaves the sandbox', guestPath);
    }
    final rootReal = await root.resolveSymbolicLinks();
    final existing = await _existingAncestor(candidate);
    if (existing != null) {
      final real = await Directory(existing).resolveSymbolicLinks();
      if (real != rootReal && !p.isWithin(rootReal, real)) {
        throw FileSystemException('symlink leaves the sandbox', guestPath);
      }
    }
    if (!mustExist) return candidate;
    if (await FileSystemEntity.type(candidate, followLinks: false) ==
        FileSystemEntityType.notFound) {
      throw FileSystemException('no such file or directory', guestPath);
    }
    final resolved = await File(candidate).resolveSymbolicLinks();
    if (resolved != rootReal && !p.isWithin(rootReal, resolved)) {
      throw FileSystemException('symlink leaves the sandbox', guestPath);
    }
    return resolved;
  }

  /// The longest existing path at or above [path], or null when even the
  /// sandbox root is missing.
  Future<String?> _existingAncestor(String path) async {
    var probe = path;
    while (true) {
      if (await FileSystemEntity.type(probe, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return probe;
      }
      final parent = p.dirname(probe);
      if (parent == probe) return null;
      probe = parent;
    }
  }

  /// Normalises [guestPath] and insists it is [guestRoot] or below it.
  String? _normalize(String guestPath) {
    if (guestPath.contains('\u0000')) return null;
    if (!guestPath.startsWith('/')) return null;
    final normalized = p.posix.normalize(guestPath);
    if (normalized == '/') return null;
    if (normalized != guestRoot && !normalized.startsWith('$guestRoot/')) {
      return null;
    }
    return normalized;
  }

  String _guestOf(String hostPath, String rootReal) {
    final relative = p.relative(hostPath, from: rootReal);
    // The UI and DSH speak POSIX paths, even when the host is Windows.
    return relative == '.'
        ? guestRoot
        : '$guestRoot/${p.split(relative).join('/')}';
  }
}
