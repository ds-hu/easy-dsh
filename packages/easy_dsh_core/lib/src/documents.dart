// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// The guest XDG Documents environment `dsh web` needs for its first default
// workspace.
//
// On Linux DSH resolves that workspace by running `xdg-user-dir DOCUMENTS`
// and refuses a missing answer or `$HOME`; neither guest image ships a
// desktop session that would provide it. Android (PRoot over Ubuntu) writes
// the environment from the host into the extracted rootfs, iOS (iSH over
// Alpine) writes it through the guest shell. The content is one contract so
// the two runtimes cannot drift apart.

import 'dart:io';

import 'deployment.dart' show SandboxPaths;

/// The guest XDG Documents environment shared by the two guest runtimes.
///
/// [package] provides the `xdg-user-dir` command, [configPath] is the file it
/// reads, and [directory] is the Documents directory it must answer. DSH
/// creates `Documents/deepseek-harness/default-workspace` under [directory]
/// itself; nothing here pre-creates that nested path.
abstract final class GuestDocuments {
  /// The package that provides the `xdg-user-dir` command.
  ///
  /// Ubuntu ships it in `main` and Alpine in `community`; the bundled iOS
  /// image, the Android base packages and both runtime repairs all name it
  /// this way.
  static const String package = 'xdg-user-dirs';

  /// The directory `xdg-user-dir DOCUMENTS` must print.
  ///
  /// It has to be inside [SandboxPaths.home] yet different from it, because
  /// DSH rejects both a failed lookup and `$HOME` itself.
  static const String directory = '${SandboxPaths.home}/Documents';

  /// The guest file that maps the XDG Documents directory.
  static const String configPath =
      '${SandboxPaths.home}/.config/user-dirs.dirs';

  /// The assignment line without its newline, shared by [config] and
  /// [writeCommandFor].
  static const String _assignment = 'XDG_DOCUMENTS_DIR="\$HOME/Documents"';

  /// The whole content of [configPath]: exactly one XDG assignment line.
  ///
  /// `xdg-user-dir` expands `$HOME` while reading it, so the file does not
  /// depend on where the guest home actually is.
  static const String config = '$_assignment\n';

  /// A shell test that succeeds when `xdg-user-dir` is on the guest `PATH`.
  static const String probeCommand = 'command -v xdg-user-dir >/dev/null 2>&1';

  /// The guest command that prints the resolved Documents directory.
  static const String queryCommand = 'xdg-user-dir DOCUMENTS';

  /// The POSIX shell command that writes [configPath] and creates [directory]
  /// in the guest, idempotently.
  ///
  /// The iOS runtime runs this through the guest shell because an iSH fakefs
  /// is not a plain host directory; Android writes the same file from the host
  /// with [writeInto]. The `home` path is single-quoted, so it may not contain
  /// a single quote; callers pass [SandboxPaths.home] or a test directory.
  static String writeCommandFor({String home = SandboxPaths.home}) {
    final documents = "'$home/Documents'";
    final configDirectory = "'$home/.config'";
    final configPath = "'$home/.config/user-dirs.dirs'";
    return 'mkdir -p $documents $configDirectory && '
        "printf '%s\\n' '$_assignment' > $configPath";
  }

  /// Writes [configPath] and creates [directory] in an extracted guest rootfs.
  ///
  /// [guestHome] is the host directory the guest sees as [SandboxPaths.home]:
  /// `<rootfs>/root` for the PRoot runtime. The file is rewritten on every
  /// call, so a rootfs an older app version left without the environment is
  /// repaired. Throws [FileSystemException] when the rootfs cannot be written;
  /// the runtime logs that and starts the server anyway.
  static Future<void> writeInto(Directory guestHome) async {
    final documents = Directory('${guestHome.path}/Documents');
    final configFile = File('${guestHome.path}/.config/user-dirs.dirs');
    await documents.create(recursive: true);
    await configFile.parent.create(recursive: true);
    await configFile.writeAsString(config, flush: true);
  }
}
