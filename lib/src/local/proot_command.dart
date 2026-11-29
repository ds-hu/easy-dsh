// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;

/// The four libraries of the pinned Termux PRoot runtime.
///
/// They are packaged in `android/app/src/main/jniLibs/<abi>/` and executed as
/// separate processes from the app's native library directory; see
/// `android/app/src/main/jniLibs/NOTICE` for provenance and licences.
abstract final class ProotLibraries {
  /// PRoot itself (`libproot_exec.so`, a PIE shared object with a linker).
  static const String exec = 'libproot_exec.so';

  /// PRoot's static guest loader, executed through `PROOT_LOADER`.
  static const String loader = 'libproot_loader.so';

  /// Samba talloc, packaged under this name so Android extracts it.
  static const String talloc = 'libtalloc.so';

  /// The SONAME PRoot's ELF actually needs (`DT_NEEDED libtalloc.so.2`).
  static const String tallocSoname = 'libtalloc.so.2';

  /// Termux libandroid-shmem, needed by PRoot's `DT_NEEDED`.
  static const String androidShmem = 'libandroid-shmem.so';

  /// The files the runtime must find in the native library directory.
  static const List<String> all = <String>[exec, loader, talloc, androidShmem];
}

/// A fully built PRoot invocation: the argv, the *host* process environment and
/// the host working directory.
final class ProotLaunch {
  /// Creates a launch description.
  const ProotLaunch({
    required this.argv,
    required this.processEnvironment,
    required this.workingDirectory,
  });

  /// The process argument vector; `argv.first` is the executable to start.
  final List<String> argv;

  /// Environment variables for the PRoot process only. The *guest* environment
  /// is passed as `KEY=value` arguments after `/usr/bin/env -i`, because
  /// `env -i` discards this one.
  final Map<String, String> processEnvironment;

  /// The host directory to start the process in. PRoot changes to its guest
  /// working directory (`-w`) itself; this only has to be a real directory, and
  /// deliberately is not inside the guest rootfs.
  final String workingDirectory;
}

/// Builds the PRoot launch recipe used by the Android local deployment.
///
/// Pure and synchronous: no Android APIs, no network, no Flutter. Everything
/// here is unit tested on the host.
abstract final class ProotCommand {
  /// The guest `PATH`, with DSH and Node first so `dsh` and `npm` resolve even
  /// when nothing else is installed.
  static const String guestPath =
      '/opt/dsh/bin:/opt/node/bin:'
      '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

  /// The `bash -lc` body: change to the guest working directory, then run the
  /// command through `eval` so compound shell snippets (`a && b`) work.
  ///
  /// `$1` and `$2` are positional arguments, never interpolated text, so the
  /// command is passed byte for byte without quoting games.
  static const String evalScript = 'cd -- "\$1" && eval "\$2"';

  /// `argv[0]` for the guest shell, so `ps` shows a recognisable name.
  static const String guestShellName = 'easy-dsh';

  /// The guest working directories are absolute paths below the guest root.
  /// A `..` segment, a NUL or a backslash is refused instead of normalised,
  /// because a workspace path must never silently become another directory.
  static String validateGuestCwd(String value) {
    final candidate = value.trim();
    if (candidate.isEmpty || !candidate.startsWith('/')) {
      throw ArgumentError.value(value, 'guestCwd', 'must be an absolute path');
    }
    if (candidate.contains('\u0000')) {
      throw ArgumentError.value(value, 'guestCwd', 'must not contain a NUL');
    }
    if (candidate.contains('\\')) {
      throw ArgumentError.value(value, 'guestCwd', 'must use forward slashes');
    }
    if (candidate.split('/').any((segment) => segment == '..')) {
      throw ArgumentError.value(value, 'guestCwd', 'must not contain ".."');
    }
    return p.posix.normalize(candidate);
  }

  /// Builds the launch for [command] (a shell snippet) run in [guestCwd].
  ///
  /// [nativeLibraryDir], [rootfsDir] and [tmpDir] are host (Android) paths and
  /// must be absolute. [environment] is merged on top of the fixed guest
  /// environment and overrides a default of the same name.
  static ProotLaunch build({
    required String nativeLibraryDir,
    required String rootfsDir,
    required String tmpDir,
    required String guestCwd,
    required String command,
    Map<String, String> environment = const <String, String>{},
  }) {
    final nativeDir = _absoluteHostPath(nativeLibraryDir, 'nativeLibraryDir');
    final rootfs = _absoluteHostPath(rootfsDir, 'rootfsDir');
    final temporary = _absoluteHostPath(tmpDir, 'tmpDir');
    final workingDirectory = _absoluteHostPath(
      p.dirname(rootfs),
      'workingDirectory',
    );
    final cwd = validateGuestCwd(guestCwd);
    _validateCommand(command);
    _validateEnvironment(environment);

    final shell = _guestShell(rootfs);
    final argv = <String>[
      p.join(nativeDir, ProotLibraries.exec),
      // Pretend to be uid 0 inside the guest: apt and npm both want root.
      '--root-id',
      // Old-style hard links cannot be made across Android's SELinux layers;
      // --link2symlink turns them into symlinks, which apt/dpkg accept.
      '--link2symlink',
      // Kill the whole traced tree if PRoot itself dies, so no guest process
      // (notably dsh web) outlives the app.
      '--kill-on-exit',
      '-r',
      rootfs,
      '-w',
      cwd,
      // Android has no /dev, /proc or /sys inside the rootfs; borrow the
      // device's own, which PRoot bind-mounts read/write.
      '-b',
      '/dev',
      '-b',
      '/proc',
      '-b',
      '/sys',
      // Discard the host environment: only the explicit guest pairs below are
      // visible inside, so neither Android variables nor LD_LIBRARY_PATH (which
      // points at PRoot's own copies of libtalloc) leak into the guest and
      // break guest binaries.
      '/usr/bin/env',
      '-i',
    ];

    final guestEnvironment = <String, String>{
      // `env -i` leaves nothing behind, so HOME must be set for npm and dsh.
      'HOME': '/root',
      'PATH': guestPath,
      // Ubuntu base has no locale setup; C.UTF-8 is always available.
      'LANG': 'C.UTF-8',
    };
    for (final entry in environment.entries) {
      guestEnvironment[entry.key] = entry.value;
    }
    for (final entry in guestEnvironment.entries) {
      argv.add('${entry.key}=${entry.value}');
    }
    argv.addAll(<String>[
      shell,
      '-lc',
      evalScript,
      guestShellName,
      cwd,
      command,
    ]);

    return ProotLaunch(
      argv: argv,
      processEnvironment: <String, String>{
        // PRoot execs this static loader instead of exec'ing the guest binary
        // directly, because Android cannot execute files from app storage.
        'PROOT_LOADER': p.join(nativeDir, ProotLibraries.loader),
        // PRoot writes its own temporary files here, not to /tmp (read-only
        // for apps).
        'PROOT_TMP_DIR': temporary,
        'TMPDIR': temporary,
        // libtalloc's SONAME is libtalloc.so.2; stageTalloc puts a copy with
        // that name in tmpDir, and nativeDir provides libandroid-shmem.so.
        'LD_LIBRARY_PATH': '$temporary:$nativeDir',
      },
      workingDirectory: workingDirectory,
    );
  }

  /// Copies `libtalloc.so` to `<tmpDir>/libtalloc.so.2`, the name PRoot's ELF
  /// is linked against, because Android only extracts files named `lib*.so`.
  ///
  /// Returns whether [nativeLibraryDir] had a talloc to stage. Safe to call
  /// before every launch: an already staged copy of the same size is kept.
  static bool stageTalloc(String nativeLibraryDir, String tmpDir) {
    final nativeDir = _absoluteHostPath(nativeLibraryDir, 'nativeLibraryDir');
    final temporary = _absoluteHostPath(tmpDir, 'tmpDir');
    final source = File(p.join(nativeDir, ProotLibraries.talloc));
    if (!source.existsSync()) return false;
    final target = File(p.join(temporary, ProotLibraries.tallocSoname));
    Directory(temporary).createSync(recursive: true);
    if (target.existsSync() && target.lengthSync() == source.lengthSync()) {
      return true;
    }
    source.copySync(target.path);
    return true;
  }

  static String _absoluteHostPath(String value, String name) {
    if (!p.isAbsolute(value)) {
      throw ArgumentError.value(value, name, 'must be an absolute host path');
    }
    if (value.contains('\u0000')) {
      throw ArgumentError.value(value, name, 'must not contain a NUL');
    }
    return p.normalize(value);
  }

  static void _validateCommand(String command) {
    if (command.trim().isEmpty) {
      throw ArgumentError.value(command, 'command', 'must not be empty');
    }
    if (command.contains('\u0000')) {
      throw ArgumentError.value(command, 'command', 'must not contain a NUL');
    }
  }

  static void _validateEnvironment(Map<String, String> environment) {
    // Shell identifier syntax: `env` itself would happily accept `A=B=C`, but
    // the UI and the guest tools must agree on what a variable is.
    final keyPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
    for (final entry in environment.entries) {
      if (!keyPattern.hasMatch(entry.key)) {
        throw ArgumentError.value(entry.key, 'environment', 'invalid key');
      }
      if (entry.value.contains('\u0000')) {
        throw ArgumentError.value(entry.key, 'environment', 'value has a NUL');
      }
    }
  }

  /// Ubuntu base ships bash; the fallback keeps a minimal image usable.
  static String _guestShell(String rootfsDir) =>
      File(p.join(rootfsDir, 'bin', 'bash')).existsSync()
      ? '/bin/bash'
      : '/bin/sh';
}
