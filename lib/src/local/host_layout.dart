// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;

/// The on-disk layout of the desktop local deployment under one app-support
/// directory. Pure path arithmetic: nothing here touches the disk, so the
/// runtime's path decisions are unit-tested without an install.
///
/// ```
/// node/VERSION/      portable Node, when the system one is unusable
/// npm-global/        the `npm install -g` prefix: bin/dsh on Unix, dsh.cmd on Windows
/// dsh-home/          DSH_HOME, the Harness's own data
/// workspace/         the one workspace, `/workspace` in the guest contract
/// downloads/         transient Node archives
/// logs/dsh-web.log   server output, appended so it survives a restart
/// home/              HOME for the child: npm's cache stays in app support
/// ```
///
/// All of it lives under the app's private storage, so removing the app
/// removes the deployment; nothing is installed system-wide and no admin
/// rights are involved.
final class HostLayout {
  /// Creates the layout under [supportDirectory].
  ///
  /// [windows] changes the portable Node's directory shape and the launcher
  /// names; it defaults to the platform this process runs on.
  HostLayout({required Directory supportDirectory, bool? windows})
    : support = Directory(p.normalize(p.absolute(supportDirectory.path))),
      windows = windows ?? Platform.isWindows;

  /// The deployment root, the `local-dsh` directory inside app support.
  final Directory support;

  /// Whether this layout follows Windows conventions.
  final bool windows;

  /// `node/`, the parent of every portable Node version.
  Directory get nodeRoot => Directory(p.join(support.path, 'node'));

  /// `downloads/`, where Node archives are written before extraction.
  Directory get downloads => Directory(p.join(support.path, 'downloads'));

  /// `logs/`.
  Directory get logs => Directory(p.join(support.path, 'logs'));

  /// The single server log, appended across restarts.
  File get webLog => File(p.join(logs.path, 'dsh-web.log'));

  /// `npm-global/`, handed to `npm install -g --prefix`.
  Directory get npmGlobal => Directory(p.join(support.path, 'npm-global'));

  /// `npm-global/bin/`, the POSIX location of installed launchers.
  Directory get npmGlobalBin => Directory(p.join(npmGlobal.path, 'bin'));

  /// `dsh-home/`, the child's `DSH_HOME`.
  Directory get dshHome => Directory(p.join(support.path, 'dsh-home'));

  /// `workspace/`, the one workspace and the `dsh web` working directory.
  Directory get workspace => Directory(p.join(support.path, 'workspace'));

  /// `home/`, the child's `HOME`.
  Directory get home => Directory(p.join(support.path, 'home'));

  /// `node/VERSION/`.
  Directory portableNodeDirectory(String version) =>
      Directory(p.join(nodeRoot.path, version));

  /// The directory to put first on PATH for a portable Node.
  ///
  /// Unix keeps the executables in `bin/`; the Windows `.zip` has `node.exe`
  /// and `npm.cmd` at the top of the extracted directory.
  Directory portableNodeBin(String version) => windows
      ? portableNodeDirectory(version)
      : Directory(p.join(portableNodeDirectory(version).path, 'bin'));

  /// The portable `node` executable inside [portableNodeDirectory].
  File portableNode(String version) => File(
    p.join(portableNodeBin(version).path, windows ? 'node.exe' : 'node'),
  );

  /// npm's CLI entry point inside a portable Node, for running npm through
  /// [portableNode] on Windows without the `.cmd` shim.
  File portableNpmCli(String version) => File(
    p.join(
      portableNodeDirectory(version).path,
      'node_modules',
      'npm',
      'bin',
      'npm-cli.js',
    ),
  );

  /// The portable `npm` executable inside [portableNodeDirectory].
  File portableNpm(String version) =>
      File(p.join(portableNodeBin(version).path, windows ? 'npm.cmd' : 'npm'));

  /// Where `npm install -g` with the app's prefix may put the DSH launcher,
  /// in the order the runtime prefers.
  ///
  /// POSIX npm writes `bin/dsh`. On Windows npm writes `dsh.cmd` directly in
  /// the prefix directory, and a `bin/` copy is accepted too so either layout
  /// is found.
  List<File> get dshLauncherCandidates => windows
      ? <File>[
          File(p.join(npmGlobal.path, 'dsh.cmd')),
          File(p.join(npmGlobalBin.path, 'dsh.cmd')),
        ]
      : <File>[File(p.join(npmGlobalBin.path, 'dsh'))];

  /// The launcher an install is expected to produce.
  File get dshLauncher => dshLauncherCandidates.first;

  /// The DSH package entry point, used when npm did not produce a launcher:
  /// the runtime then runs it through the chosen Node.
  List<File> get dshModuleEntryCandidates => windows
      ? <File>[
          File(
            p.join(
              npmGlobal.path,
              'node_modules',
              '@deepseek-ai',
              'dsh',
              'lib',
              'bin.js',
            ),
          ),
        ]
      : <File>[
          File(
            p.join(
              npmGlobal.path,
              'lib',
              'node_modules',
              '@deepseek-ai',
              'dsh',
              'lib',
              'bin.js',
            ),
          ),
        ];
}
