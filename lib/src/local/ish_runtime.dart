// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:path/path.dart' as p;

import 'doc_tools.dart';
import 'host_process.dart'
    show
        DshWebAnnouncement,
        firstVersionLine,
        parseDshWebAnnouncement,
        redactDshWebLaunchToken,
        summarizeHostFailure;
import 'ish_lines.dart';
import 'ish_native.dart';
import 'runtime.dart';

/// The iOS local deployment: an in-process iSH aarch64 Linux running a pinned
/// Alpine root filesystem, with Node.js and `@deepseek-ai/dsh` inside.
///
/// Unlike the Android runtime this one has no downloadable pieces. The kernel,
/// the emulator and the Alpine image are compiled into the app by
/// ios/sandbox/build_ish.sh and prepare_alpine_rootfs.sh; the only work at
/// install time is unpacking the fakefs image, booting the kernel and
/// installing the DSH package from npm. That is also why [distros] offers a
/// single, non-negotiable option.
///
/// The native half is ios/Runner/Ish (GPLv3, see ios/sandbox/NOTICE); this
/// class is only the Dart side of that channel plus the provisioning policy.
///
/// Failures are thrown as [LocalRuntimeException] with stable codes the UI
/// localizes: `unsupported_platform`, `sandbox_unavailable`, `ish_boot_failed`,
/// `rootfs_missing`, `rootfs_extract_failed`, `disk_full`,
/// `base_packages_failed`, `node_missing`, `npm_failed`, `dsh_start_timeout`,
/// `relaunch_required`, `remove_failed`.
final class IshRuntime implements LocalEnvironmentRuntime {
  /// Creates the runtime under [supportDirectory] (the app support directory,
  /// injectable for tests).
  IshRuntime({required Directory supportDirectory, IshNative? native})
    : _support = Directory(p.normalize(p.absolute(supportDirectory.path))),
      _native = native ?? IshNative() {
    _native.listen();
  }

  /// The single distribution this runtime ships, and the id the book stores.
  static const String distroId = 'alpine-3.24.4';

  /// What the picker calls it.
  static const String distroLabel = 'Alpine 3.24.4';

  /// The Node.js the bundled image carries (Alpine 3.24 main, nodejs
  /// 24.22.3-r0). Kept here so probe() can answer the version-picker question
  /// without booting anything.
  static const String nodeTarget = 'v24.22.3';

  /// The bundled rootfs zip's name in the app bundle.
  static const String rootfsBundleName = 'alpine-rootfs.zip';

  /// The fakefs image plus the npm install need well over a gigabyte while
  /// they are in flight; refuse before writing anything when the volume is
  /// clearly too small.
  static const int requiredFreeBytes = 1200 * 1024 * 1024;

  /// DSH's npm dependency tree is big and every byte runs on the emulator;
  /// a cold install is minutes, never seconds.
  static const Duration npmTimeout = Duration(minutes: 45);
  static const Duration packageTimeout = Duration(minutes: 10);
  static const Duration commandTimeout = Duration(minutes: 2);
  static const Duration serverStartTimeout = Duration(seconds: 90);

  /// The guest check that the packages the image is built with are usable.
  ///
  /// `xdg-user-dir` is included because DSH's first-use workspace lookup
  /// refuses `$HOME`; see [GuestDocuments]. The image ships all of them, so a
  /// failure means a damaged image or a rootfs from an older revision.
  static const String _basePackagesCheck =
      'command -v bash >/dev/null 2>&1 && '
      'command -v sed >/dev/null 2>&1 && '
      '${GuestDocuments.probeCommand} && '
      'echo base-ok';

  final Directory _support;
  final IshNative _native;

  bool _booted = false;
  bool _disposed = false;
  int _runSequence = 0;

  _RunHandle? _serverHandle;
  int? _serverExitCode;

  Directory get _sandboxDir => Directory(p.join(_support.path, 'ish'));
  Directory get _rootfsDir => Directory(p.join(_sandboxDir.path, 'rootfs'));
  File get _installMarker => File(p.join(_sandboxDir.path, 'install.json'));
  File get _rootfsVersionFile => File(p.join(_rootfsDir.path, '.version'));

  // Written outside _sandboxDir so it survives remove(): it records that the
  // kernel this process booted has had its root filesystem deleted, which iSH
  // cannot recover from without a relaunch.
  File get _relaunchMarker =>
      File(p.join(_support.path, 'ish-relaunch-required'));

  @override
  LocalRuntimeKind get kind => LocalRuntimeKind.ish;

  @override
  String get platformLabel => 'iOS';

  @override
  String get defaultDistroId => distroId;

  @override
  Future<List<LocalDistroOption>> distros() async {
    if (!Platform.isIOS) {
      throw const LocalRuntimeException(
        'unsupported_platform',
        'the iSH runtime only runs on iOS',
      );
    }
    // Fail now rather than after the user confirms: a build without the
    // sandbox resources can never install this environment.
    try {
      await _native.bundlePath(rootfsBundleName);
    } on IshBridgeException catch (error) {
      throw LocalRuntimeException(
        error.code == 'sandbox_unavailable'
            ? 'sandbox_unavailable'
            : 'rootfs_missing',
        error.message,
      );
    }
    return const <LocalDistroOption>[
      LocalDistroOption(
        id: distroId,
        label: distroLabel,
        detail: 'arm64 · bundled rootfs',
      ),
    ];
  }

  @override
  Future<LocalProbe> probe() async {
    if (!Platform.isIOS) {
      return const LocalProbe(
        supported: false,
        unsupportedReason: 'unsupported_platform',
        arch: 'arm64',
      );
    }
    final Map<String, Object?> info;
    try {
      info = await _native.probe();
    } on IshBridgeException catch (error) {
      // A missing bridge (a build without the sandbox linked in) and a failed
      // probe are both "this device cannot run the environment"; the launcher
      // has one sentence for that case.
      return LocalProbe(
        supported: false,
        unsupportedReason: error.code == 'sandbox_unavailable'
            ? 'unsupported_platform'
            : error.code,
        arch: 'arm64',
      );
    }
    final marker = await _readInstallMarker();
    final installed = marker != null && await _rootfsLooksComplete();
    final label = installed ? await _rootfsLabel() : null;
    final diskBytes = info['diskBytes'];
    return LocalProbe(
      supported: true,
      rootfsReady: installed,
      distroLabel: label,
      arch: 'arm64',
      diskBytes: diskBytes is int ? diskBytes : null,
      sandboxPath: SandboxPaths.home,
      nodeVersion: _stringValue(marker?['node']),
      nodeTarget: nodeTarget,
    );
  }

  @override
  Future<void> install({
    required String distroId,
    bool withOffice = false,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    final chosen = distroId.isEmpty ? IshRuntime.distroId : distroId;
    if (chosen != IshRuntime.distroId) {
      // The book is shared across platforms and may name a distribution this
      // runtime does not ship (there is exactly one image on iOS). Provision
      // what we have instead of leaving a retry loop that can never succeed.
      onEvent(
        LocalDeployEvent.log(
          LocalStep.runtime,
          'ignoring requested distribution "$chosen"; this build ships '
          '$distroId',
        ),
      );
    }
    await _clearRelaunchMarkerWhenSafe();
    try {
      await _step(onEvent, LocalStep.runtime, () async {
        onEvent(
          const LocalDeployEvent(
            step: LocalStep.runtime,
            state: LocalStepState.running,
            detail: 'iSH aarch64 · asbestos interpreter',
          ),
        );
        final info = await _native.probe();
        if (info['kernel'] == null) {
          throw const LocalRuntimeException(
            'sandbox_unavailable',
            'the iSH bridge answered without a kernel identity',
          );
        }
      });

      String? nodeVersion;
      String? npmVersion;
      await _step(onEvent, LocalStep.rootfs, () async {
        await _installRootfs(onEvent);
      });
      await _step(onEvent, LocalStep.base, () async {
        await _ensureBooted();
        await _ensureBasePackages(onEvent);
      });
      await _step(onEvent, LocalStep.node, () async {
        final resolved = await _ensureNode(onEvent);
        nodeVersion = resolved.$1;
        npmVersion = resolved.$2;
      });
      String? dshVersion;
      await _step(onEvent, LocalStep.dsh, () async {
        dshVersion = await _installDshPackage(onEvent);
      });
      if (withOffice) {
        await _step(onEvent, LocalStep.office, () async {
          await _installDocTools(onEvent);
        });
      } else {
        onEvent(
          const LocalDeployEvent(
            step: LocalStep.office,
            state: LocalStepState.skipped,
            detail: 'not selected',
          ),
        );
      }
      await _step(onEvent, LocalStep.check, () async {
        await _verifySandbox(onEvent);
        final version = firstVersionLine(
          (await _exec(
            'dsh --version',
            timeout: commandTimeout,
            step: LocalStep.check,
            onEvent: onEvent,
          )).stdout,
        );
        if (version != null) dshVersion = version;
        if (dshVersion == null) {
          throw const LocalRuntimeException(
            'dsh_version_failed',
            'dsh printed no version',
          );
        }
      });

      await _writeInstallMarker(
        distro: chosen,
        node: nodeVersion,
        npm: npmVersion,
        dsh: dshVersion,
        office: withOffice,
      );
    } on LocalRuntimeException {
      rethrow;
    } on IshBridgeException catch (error) {
      throw _asRuntimeError(error, 'install_failed');
    } on FileSystemException catch (error) {
      throw _asRuntimeException(error, 'install_failed');
    } on Object catch (error) {
      throw LocalRuntimeException('install_failed', '$error');
    }
  }

  @override
  Future<void> installOffice({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    final marker = await _readInstallMarker();
    if (marker == null || !await _rootfsLooksComplete()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    try {
      await _ensureBooted();
      await _step(onEvent, LocalStep.office, () async {
        await _installDocTools(onEvent);
      });
      await _writeInstallMarker(
        distro: _stringValue(marker['distro']) ?? distroId,
        node: _stringValue(marker['node']),
        npm: _stringValue(marker['npm']),
        dsh: _stringValue(marker['dsh']),
        office: true,
      );
    } on LocalRuntimeException {
      rethrow;
    } on IshBridgeException catch (error) {
      throw _asRuntimeError(error, 'npm_failed');
    } on Object catch (error) {
      throw LocalRuntimeException('npm_failed', '$error');
    }
  }

  @override
  Future<void> updateDsh({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    if (!await _hasInstalledEnvironment()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    for (final step in <LocalStep>[
      LocalStep.runtime,
      LocalStep.rootfs,
      LocalStep.base,
    ]) {
      onEvent(LocalDeployEvent(step: step, state: LocalStepState.skipped));
    }
    try {
      await _ensureBooted();
      String? nodeVersion;
      String? npmVersion;
      await _step(onEvent, LocalStep.node, () async {
        final resolved = await _ensureNode(onEvent);
        nodeVersion = resolved.$1;
        npmVersion = resolved.$2;
      });
      String? dshVersion;
      await _step(onEvent, LocalStep.dsh, () async {
        dshVersion = await _installDshPackage(onEvent);
      });
      // Updating DSH never touches the document tools the user chose.
      onEvent(
        const LocalDeployEvent(
          step: LocalStep.office,
          state: LocalStepState.skipped,
          detail: 'left as installed',
        ),
      );
      await _step(onEvent, LocalStep.check, () async {
        await _verifySandbox(onEvent);
      });
      final existing = await _readInstallMarker();
      await _writeInstallMarker(
        distro: _stringValue(existing?['distro']) ?? distroId,
        node: nodeVersion,
        npm: npmVersion,
        dsh: dshVersion,
        office: existing?['office'] == true,
      );
    } on LocalRuntimeException {
      rethrow;
    } on IshBridgeException catch (error) {
      throw _asRuntimeError(error, 'npm_failed');
    } on Object catch (error) {
      throw LocalRuntimeException('npm_failed', '$error');
    }
  }

  @override
  Future<LocalServer> start({
    required int port,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    void Function(LocalStartStage stage)? onStage,
    void Function(int exitCode)? onServerExit,
  }) async {
    await stop();
    if (!await _hasInstalledEnvironment()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    await _ensureBooted();
    // `dsh web` resolves its first default workspace with
    // `xdg-user-dir DOCUMENTS`; write the XDG Documents environment before the
    // server starts. Best effort: a failure only logs and the server still
    // starts, DSH just cannot create its automatic workspace.
    await _prepareDocumentsEnvironment(onLog);

    final startPort = await localStartPort(port);
    final guestEnvironment = <String, String>{
      'DSH_HOME': SandboxPaths.dshHome,
      ...environment,
    };
    final command =
        'export PATH=/usr/local/bin:\$PATH; '
        'dsh web --port $startPort --no-open';

    final announcement = Completer<DshWebAnnouncement>();
    final handle = await _startRun(
      command: command,
      environment: guestEnvironment,
      onLine: (String line, bool isError) {
        final redacted = redactDshWebLaunchToken(line);
        onLog(redacted);
        if (announcement.isCompleted) return;
        final parsed = parseDshWebAnnouncement(line);
        if (parsed != null) announcement.complete(parsed);
      },
    );
    _serverHandle = handle;
    _serverExitCode = null;
    // The guest command exists from here on; the remaining start time is
    // `dsh web` booting inside the guest and printing its URL. Report it after
    // the handle is stored so a fast exit is still observed against the active
    // run.
    onStage?.call(LocalStartStage.booting);
    unawaited(_watchServerExit(handle, onServerExit));

    // The printed URL is the readiness signal: `dsh web` prints it once it is
    // listening, so there is no separate health request to wait for.
    final stopwatch = Stopwatch()..start();
    while (!announcement.isCompleted) {
      final exitCode = _serverExitCode;
      if (exitCode != null) {
        await stop();
        throw LocalRuntimeException(
          'dsh_start_timeout',
          'dsh web exited with code $exitCode before printing its URL',
        );
      }
      if (stopwatch.elapsed > serverStartTimeout) {
        await stop();
        throw const LocalRuntimeException(
          'dsh_start_timeout',
          'dsh web did not print its URL',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final announced = await announcement.future;
    return LocalServer(
      port: announced.port,
      uri: announced.uri,
      launchToken: announced.token,
    );
  }

  @override
  Future<void> stopAdoptedServer(int pid) async {
    // iSH runs inside this process; there is no host pid to signal.
  }

  @override
  Future<void> stop() async {
    final handle = _serverHandle;
    _serverHandle = null;
    _serverExitCode = null;
    if (handle == null) return;
    await handle.cancel();
  }

  @override
  Future<LocalVersions> versions() async {
    final marker = await _readInstallMarker();
    if (marker == null || !await _rootfsLooksComplete()) {
      return const LocalVersions(arch: 'arm64');
    }
    return LocalVersions(
      node: _stringValue(marker['node']),
      npm: _stringValue(marker['npm']),
      dsh: _stringValue(marker['dsh']),
      rootfs: await _rootfsLabel(),
      arch: 'arm64',
      officeInstalled: marker['office'] == true,
    );
  }

  @override
  Future<LocalFileSystem> files() async {
    if (!await _hasInstalledEnvironment()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    // The sandbox home lives inside the guest filesystem, so the kernel has to
    // be running even if the user only opens the file manager after a relaunch.
    await _ensureBooted();
    return _IshFileSystem(_native);
  }

  @override
  Future<void> remove() async {
    await stop();
    final wasBooted = _booted;
    try {
      if (await _sandboxDir.exists()) {
        await _sandboxDir.delete(recursive: true);
      }
      if (await _relaunchMarker.exists()) {
        await _relaunchMarker.delete();
      }
    } on FileSystemException catch (error) {
      throw _asRuntimeException(error, 'remove_failed');
    }
    if (wasBooted) {
      // The kernel is still holding the deleted fakefs open. Nothing can be
      // re-extracted into this process; the next launch starts clean.
      await _relaunchMarker.create(recursive: true);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    await _native.dispose();
  }

  // ------------------------------------------------------- install steps

  Future<void> _installRootfs(void Function(LocalDeployEvent) onEvent) async {
    // A complete image is reused even when the previous attempt stopped
    // partway (no install marker yet): re-extracting would be minutes of
    // work, and the kernel may already be booted against it.
    if (await _rootfsLooksComplete()) {
      onEvent(
        const LocalDeployEvent.log(
          LocalStep.rootfs,
          'bundled Alpine image already extracted',
        ),
      );
      return;
    }
    if (_booted) {
      // The kernel is holding the old data directory open; replacing it would
      // leave the guest reading deleted files.
      throw const LocalRuntimeException(
        'relaunch_required',
        'the kernel is already running against the old image; '
            'relaunch the app before reinstalling',
      );
    }
    final String bundleZip;
    try {
      bundleZip = await _native.bundlePath(rootfsBundleName);
    } on IshBridgeException catch (error) {
      throw LocalRuntimeException('rootfs_missing', error.message);
    }
    final zipFile = File(bundleZip);
    if (!await zipFile.exists()) {
      throw LocalRuntimeException('rootfs_missing', bundleZip);
    }
    if (await _relaunchMarker.exists()) {
      throw const LocalRuntimeException(
        'relaunch_required',
        'the previous environment was deleted while the kernel was running; '
            'relaunch the app to install again',
      );
    }

    final available = await _freeDiskBytes();
    if (available != null && available < requiredFreeBytes) {
      throw LocalRuntimeException(
        'disk_full',
        'need ${requiredFreeBytes ~/ (1024 * 1024)} MB free, '
            'have ${available ~/ (1024 * 1024)} MB',
      );
    }

    final staging = Directory(p.join(_sandboxDir.path, 'rootfs.part'));
    if (await staging.exists()) {
      await staging.delete(recursive: true);
    }
    await _sandboxDir.create(recursive: true);
    await staging.create(recursive: true);
    final zipPath = zipFile.path;
    final stagingPath = staging.path;
    onEvent(
      const LocalDeployEvent(
        step: LocalStep.rootfs,
        state: LocalStepState.running,
        detail: 'extracting the bundled Alpine image',
      ),
    );
    try {
      await Isolate.run(() => _extractRootfsArchive(zipPath, stagingPath));
    } on Object catch (error) {
      await _deleteQuietly(staging);
      throw LocalRuntimeException('rootfs_extract_failed', '$error');
    }
    if (!await File(p.join(stagingPath, 'data', 'bin', 'sh')).exists() ||
        !await File(p.join(stagingPath, 'meta.db')).exists()) {
      await _deleteQuietly(staging);
      throw const LocalRuntimeException(
        'rootfs_extract_failed',
        'the extracted image has no fakefs data or metadata',
      );
    }
    if (await _rootfsDir.exists()) {
      await _rootfsDir.delete(recursive: true);
    }
    await staging.rename(_rootfsDir.path);
    onEvent(
      LocalDeployEvent(
        step: LocalStep.rootfs,
        state: LocalStepState.running,
        detail: 'Alpine ${await _rootfsVersion() ?? ''} extracted',
      ),
    );
  }

  Future<void> _ensureBasePackages(
    void Function(LocalDeployEvent) onEvent,
  ) async {
    final verify = await _exec(
      _basePackagesCheck,
      timeout: commandTimeout,
      step: LocalStep.base,
    );
    if (verify.exitCode == 0) return;
    // The image is built with these packages, so a failure means a damaged
    // image or a rootfs from an older revision. Try the guest's own apk once;
    // if that fails, the build-time image is the problem, not the device.
    onEvent(
      const LocalDeployEvent.log(
        LocalStep.base,
        'base packages missing; running apk add',
      ),
    );
    final result = await _exec(
      'apk add --no-cache --no-progress bash coreutils ca-certificates '
      '${GuestDocuments.package}',
      timeout: packageTimeout,
      step: LocalStep.base,
      onEvent: onEvent,
    );
    if (result.exitCode != 0) {
      throw LocalRuntimeException(
        'base_packages_failed',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stdout: result.stdoutLines,
          stderr: result.stderrLines,
        ),
      );
    }
    final recheck = await _exec(
      _basePackagesCheck,
      timeout: commandTimeout,
      step: LocalStep.base,
    );
    if (recheck.exitCode != 0) {
      throw const LocalRuntimeException(
        'base_packages_failed',
        'the base packages are still unavailable after apk add',
      );
    }
  }

  /// Writes the guest's XDG user-directories file and makes sure
  /// `xdg-user-dir` is available, best effort.
  ///
  /// On Linux `dsh web` resolves its first default workspace with
  /// `xdg-user-dir DOCUMENTS` and refuses a missing answer or `$HOME`; without
  /// this environment it reports that it cannot create the default workspace.
  /// The bundled image ships the package, and this writes the file before
  /// every start. An environment extracted from an image built before the
  /// package was added gets it from `apk add` on its first start after the
  /// update.
  ///
  /// Failures only lose DSH's automatic workspace: the server still starts and
  /// the reason goes to [onLog].
  Future<void> _prepareDocumentsEnvironment(
    void Function(String line) onLog,
  ) async {
    try {
      // One guest run for the normal case: write the file and prove the tool
      // is there. Each iSH command costs an emulator round trip, so the check
      // rides along instead of being a second exec.
      final prepare = await _exec(
        '${GuestDocuments.writeCommandFor()} && ${GuestDocuments.probeCommand}',
        timeout: commandTimeout,
        step: LocalStep.base,
      );
      if (prepare.exitCode == 0) return;
      onLog('[XDG Documents setup incomplete; running apk add]');
      final install = await _exec(
        'apk add --no-cache --no-progress ${GuestDocuments.package}',
        timeout: packageTimeout,
        step: LocalStep.base,
        onEvent: (LocalDeployEvent event) {
          final detail = event.detail;
          if (detail != null) onLog(detail);
        },
      );
      if (install.exitCode != 0) {
        onLog(
          '[xdg-user-dirs install failed; '
          'DSH may not create its default workspace]',
        );
        return;
      }
      onLog('[xdg-user-dirs installed]');
      final query = await _exec(
        GuestDocuments.queryCommand,
        timeout: commandTimeout,
        step: LocalStep.base,
      );
      final answer = query.stdoutLines.isEmpty
          ? null
          : query.stdoutLines.last.trim();
      if (query.exitCode != 0 || answer != GuestDocuments.directory) {
        onLog(
          '[xdg-user-dir answered ${answer ?? 'nothing'}; '
          'DSH may not create its default workspace]',
        );
      }
    } on Object catch (error) {
      onLog('[XDG Documents setup failed: $error]');
    }
  }

  Future<(String?, String?)> _ensureNode(
    void Function(LocalDeployEvent) onEvent,
  ) async {
    var result = await _exec(
      'node --version && npm --version',
      timeout: commandTimeout,
      step: LocalStep.node,
    );
    if (result.exitCode != 0) {
      onEvent(
        const LocalDeployEvent.log(
          LocalStep.node,
          'Node.js missing; running apk add nodejs npm',
        ),
      );
      final install = await _exec(
        'apk add --no-cache --no-progress nodejs npm',
        timeout: packageTimeout,
        step: LocalStep.node,
        onEvent: onEvent,
      );
      if (install.exitCode != 0) {
        throw LocalRuntimeException(
          'node_missing',
          summarizeHostFailure(
            exitCode: install.exitCode,
            stdout: install.stdoutLines,
            stderr: install.stderrLines,
          ),
        );
      }
      result = await _exec(
        'node --version && npm --version',
        timeout: commandTimeout,
        step: LocalStep.node,
      );
    }
    final versions = nodeAndNpmVersions(result.stdout);
    final node = versions.node;
    final npm = versions.npm;
    if (node == null) {
      throw LocalRuntimeException(
        'node_missing',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stdout: result.stdoutLines,
          stderr: result.stderrLines,
        ),
      );
    }
    if (!nodeVersionIsUsable(node)) {
      throw LocalRuntimeException(
        'node_missing',
        'node $node is older than the Node.js minimum DSH requires',
      );
    }
    onEvent(LocalDeployEvent.log(LocalStep.node, 'node $node · npm $npm'));
    return (node, npm);
  }

  Future<String?> _installDshPackage(
    void Function(LocalDeployEvent) onEvent,
  ) async {
    onEvent(
      const LocalDeployEvent.log(
        LocalStep.dsh,
        'npm install -g @deepseek-ai/dsh@latest (several minutes on the emulator)',
      ),
    );
    final install = await _exec(
      'npm install -g @deepseek-ai/dsh@latest --no-audit --no-fund',
      timeout: npmTimeout,
      step: LocalStep.dsh,
      onEvent: onEvent,
    );
    if (install.exitCode != 0) {
      throw LocalRuntimeException(
        'npm_failed',
        summarizeHostFailure(
          exitCode: install.exitCode,
          stdout: install.stdoutLines,
          stderr: install.stderrLines,
        ),
      );
    }
    final versionResult = await _exec(
      'dsh --version',
      timeout: commandTimeout,
      step: LocalStep.dsh,
    );
    final version = firstVersionLine(versionResult.stdout);
    if (version == null) {
      throw LocalRuntimeException(
        'dsh_version_failed',
        summarizeHostFailure(
          exitCode: versionResult.exitCode,
          stdout: versionResult.stdoutLines,
          stderr: versionResult.stderrLines,
        ),
      );
    }
    onEvent(LocalDeployEvent.log(LocalStep.dsh, 'dsh $version installed'));
    return version;
  }

  /// `npm install -g @deepseek-ai/libreoffice-kit-wasm`: the optional document
  /// preview engine. Slow on the emulator (146 MB unpacked) but arch-neutral:
  /// the engine is WebAssembly, so it needs no per-architecture build.
  Future<void> _installDocTools(void Function(LocalDeployEvent) onEvent) async {
    onEvent(
      LocalDeployEvent.log(
        LocalStep.office,
        'npm install -g $docToolsSpec (several minutes on the emulator)',
      ),
    );
    final install = await _exec(
      'npm install -g $docToolsSpec --no-audit --no-fund',
      timeout: npmTimeout,
      step: LocalStep.office,
      onEvent: onEvent,
    );
    if (install.exitCode != 0) {
      throw LocalRuntimeException(
        'npm_failed',
        summarizeHostFailure(
          exitCode: install.exitCode,
          stdout: install.stdoutLines,
          stderr: install.stderrLines,
        ),
      );
    }
    onEvent(
      LocalDeployEvent.log(LocalStep.office, '$docToolsPackage installed'),
    );
  }

  Future<void> _verifySandbox(void Function(LocalDeployEvent) onEvent) async {
    final result = await _exec(
      'mkdir -p /root && '
      'test -w /root && '
      'node -e "process.exit(0)" && '
      'echo check-ok',
      timeout: commandTimeout,
      step: LocalStep.check,
      onEvent: onEvent,
    );
    if (result.exitCode != 0) {
      throw LocalRuntimeException(
        'base_packages_failed',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stdout: result.stdoutLines,
          stderr: result.stderrLines,
        ),
      );
    }
  }

  Future<void> _step(
    void Function(LocalDeployEvent) onEvent,
    LocalStep step,
    Future<void> Function() body,
  ) async {
    onEvent(LocalDeployEvent(step: step, state: LocalStepState.running));
    try {
      await body();
      onEvent(LocalDeployEvent(step: step, state: LocalStepState.done));
    } on LocalRuntimeException catch (error) {
      onEvent(
        LocalDeployEvent(
          step: step,
          state: LocalStepState.failed,
          detail: error.detail,
        ),
      );
      rethrow;
    } on Object catch (error) {
      onEvent(
        LocalDeployEvent(
          step: step,
          state: LocalStepState.failed,
          detail: '$error',
        ),
      );
      rethrow;
    }
  }

  // --------------------------------------------------------- kernel boot

  Future<void> _ensureBooted() async {
    if (_booted) return;
    if (await _relaunchMarker.exists()) {
      throw const LocalRuntimeException(
        'relaunch_required',
        'the kernel from the previous environment is still running; '
            'relaunch the app before installing again',
      );
    }
    if (!await _rootfsLooksComplete()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'the fakefs image is not extracted yet',
      );
    }
    final info = await _native.probe();
    if (info['booted'] != true) {
      try {
        await _native.boot(_rootfsDir.path);
      } on IshBridgeException catch (error) {
        throw LocalRuntimeException(
          error.code == 'rootfs_missing' ? 'rootfs_missing' : 'ish_boot_failed',
          error.message,
        );
      }
    }
    _booted = true;
  }

  Future<void> _clearRelaunchMarkerWhenSafe() async {
    if (!await _relaunchMarker.exists()) return;
    if (_booted) {
      throw const LocalRuntimeException(
        'relaunch_required',
        'the kernel from the previous environment is still running; '
            'relaunch the app before installing again',
      );
    }
    try {
      await _relaunchMarker.delete();
    } on FileSystemException {
      // The next launch retries; a leftover marker only blocks install when
      // this process booted the deleted rootfs.
    }
  }

  // ------------------------------------------------------- run plumbing

  int _nextRunId() => ++_runSequence;

  Future<_RunHandle> _startRun({
    required String command,
    Map<String, String> environment = const <String, String>{},
    Duration timeout = Duration.zero,
    void Function(String line, bool isError)? onLine,
  }) async {
    final runId = _nextRunId();
    final session = _RunSession(runId, onLine: onLine);
    final subscription = _native.events
        .where((IshRunEvent event) => event.runId == runId)
        .listen(session.handle);
    try {
      await _native.run(
        runId: runId,
        command: command,
        cwd: SandboxPaths.home,
        environment: environment,
        timeout: timeout,
      );
    } on Object {
      await subscription.cancel();
      session.abandon();
      rethrow;
    }
    return _RunHandle(
      runId: runId,
      subscription: subscription,
      result: session.result,
      native: _native,
    );
  }

  /// Records the server's own exit and tells the controller.
  ///
  /// A stop() clears [_serverHandle] before cancelling the run, so a requested
  /// shutdown returns before the callback and never looks like a crash. A run
  /// that could not start is the start's own failure, not a server exit.
  Future<void> _watchServerExit(
    _RunHandle handle,
    void Function(int exitCode)? onServerExit,
  ) async {
    final _CommandResult result;
    try {
      result = await handle.result;
    } on Object {
      return;
    }
    if (!identical(_serverHandle, handle)) return;
    _serverExitCode = result.exitCode;
    onServerExit?.call(result.exitCode);
  }

  Future<_CommandResult> _exec(
    String command, {
    required Duration timeout,
    required LocalStep step,
    void Function(LocalDeployEvent event)? onEvent,
  }) async {
    final handle = await _startRun(
      command: command,
      timeout: timeout,
      onLine: (String line, bool isError) {
        if (onEvent != null) {
          onEvent(LocalDeployEvent.log(step, line));
        }
      },
    );
    try {
      // The native side enforces the timeout itself; this is a backstop so a
      // kernel bug can never leave the deployment UI waiting forever.
      return await handle.result.timeout(
        timeout + const Duration(seconds: 60),
        onTimeout: () async {
          await handle.cancel();
          throw LocalRuntimeException(
            _timeoutCodeForStep(step),
            'the guest command timed out after ${timeout.inMinutes} minutes',
          );
        },
      );
    } finally {
      await handle.close();
    }
  }

  /// The step-specific code to report when a command runs away, so the UI
  /// explains it in the same words as the step's own failure.
  String _timeoutCodeForStep(LocalStep step) => switch (step) {
    LocalStep.base => 'base_packages_failed',
    LocalStep.node => 'node_missing',
    LocalStep.dsh || LocalStep.office || LocalStep.check => 'npm_failed',
    LocalStep.runtime => 'ish_boot_failed',
    LocalStep.rootfs => 'rootfs_extract_failed',
  };

  // --------------------------------------------------------- filesystem

  Future<Map<String, dynamic>?> _readInstallMarker() async {
    try {
      if (!await _installMarker.exists()) return null;
      final decoded = jsonDecode(await _installMarker.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// Rewrites the install marker. [office] is the document-tool state the
  /// caller just established: this runtime's tree lives inside the guest image,
  /// so a host stat cannot answer it and the marker is the record.
  Future<void> _writeInstallMarker({
    required String distro,
    String? node,
    String? npm,
    String? dsh,
    bool office = false,
  }) async {
    await _sandboxDir.create(recursive: true);
    final document = <String, Object?>{
      'distro': distro,
      'node': node,
      'npm': npm,
      'dsh': dsh,
      'office': office,
      'arch': 'arm64',
      'installedAt': DateTime.now().toUtc().toIso8601String(),
    };
    await _installMarker.writeAsString(jsonEncode(document), flush: true);
  }

  Future<bool> _hasInstalledEnvironment() async {
    if (await _readInstallMarker() == null) return false;
    return _rootfsLooksComplete();
  }

  Future<bool> _rootfsLooksComplete() async {
    if (!await _rootfsVersionFile.exists()) return false;
    if (!await File(p.join(_rootfsDir.path, 'meta.db')).exists()) return false;
    if (!await File(p.join(_rootfsDir.path, 'data', 'bin', 'sh')).exists()) {
      return false;
    }
    return true;
  }

  Future<String?> _rootfsVersion() async {
    try {
      if (!await _rootfsVersionFile.exists()) return null;
      final raw = (await _rootfsVersionFile.readAsString()).trim();
      return raw.isEmpty ? null : raw;
    } on FileSystemException {
      return null;
    }
  }

  Future<String?> _rootfsLabel() async {
    final raw = await _rootfsVersion();
    return raw == null ? null : rootfsLabelFromVersion(raw);
  }

  Future<int?> _freeDiskBytes() async {
    try {
      final info = await _native.probe();
      final value = info['diskBytes'];
      if (value is int) return value;
      if (value is num) return value.toInt();
    } on IshBridgeException {
      return null;
    }
    return null;
  }

  Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) {
        await entity.delete(recursive: true);
      }
    } on FileSystemException {
      // A partial extraction is replaced on the next attempt.
    }
  }

  // ------------------------------------------------------------ helpers

  String? _stringValue(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  LocalRuntimeException _asRuntimeError(Object error, String fallbackCode) {
    if (error is LocalRuntimeException) return error;
    if (error is IshBridgeException) {
      final code = switch (error.code) {
        'rootfs_missing' => 'rootfs_missing',
        'ish_boot_failed' => 'ish_boot_failed',
        'sandbox_unavailable' => 'sandbox_unavailable',
        'disk_full' => 'disk_full',
        'command_start_failed' => 'command_start_failed',
        _ => fallbackCode,
      };
      return LocalRuntimeException(code, error.message);
    }
    if (error is FileSystemException) {
      return _asRuntimeException(error, fallbackCode);
    }
    return LocalRuntimeException(fallbackCode, '$error');
  }

  LocalRuntimeException _asRuntimeException(
    FileSystemException error,
    String fallbackCode,
  ) {
    final message = error.message;
    if (message.contains('No space left') || error.osError?.errorCode == 28) {
      return LocalRuntimeException('disk_full', message);
    }
    return LocalRuntimeException(fallbackCode, message);
  }
}

/// Extracts the bundled fakefs zip. Runs in a worker isolate (see the call
/// site) so the UI stays alive during the couple of minutes a cold extraction
/// can take.
///
/// A top-level function (not a closure) because [Isolate.run] sends the
/// closure to a fresh isolate; only strings cross the boundary.
Future<void> _extractRootfsArchive(
  String zipPath,
  String destinationPath,
) async {
  // archive's path-based extractor streams the zip, refuses entries that
  // escape the destination (the image is build output, not user data) and
  // throws instead of skipping a damaged entry.
  await extractFileToDisk(zipPath, destinationPath, throwOnError: true);
}

/// One live guest command, decoded per stream into lines.
final class _RunSession {
  _RunSession(this.runId, {this.onLine});

  final int runId;
  final void Function(String line, bool isError)? onLine;

  final IshLineBuffer _stdout = IshLineBuffer();
  final IshLineBuffer _stderr = IshLineBuffer();
  final List<String> stdoutLines = <String>[];
  final List<String> stderrLines = <String>[];
  final Completer<_CommandResult> _result = Completer<_CommandResult>();

  Future<_CommandResult> get result => _result.future;

  void handle(IshRunEvent event) {
    switch (event.kind) {
      case IshRunEventKind.stdout:
        if (event.bytes != null) {
          for (final line in _stdout.add(event.bytes!)) {
            stdoutLines.add(line);
            onLine?.call(line, false);
          }
        }
      case IshRunEventKind.stderr:
        if (event.bytes != null) {
          for (final line in _stderr.add(event.bytes!)) {
            stderrLines.add(line);
            onLine?.call(line, true);
          }
        }
      case IshRunEventKind.exit:
        for (final line in _stdout.flush()) {
          stdoutLines.add(line);
          onLine?.call(line, false);
        }
        for (final line in _stderr.flush()) {
          stderrLines.add(line);
          onLine?.call(line, true);
        }
        if (!_result.isCompleted) {
          _result.complete(
            _CommandResult(
              exitCode: event.exitCode ?? -1,
              stdoutLines: stdoutLines,
              stderrLines: stderrLines,
            ),
          );
        }
    }
  }

  /// Called when the native run could not even start; frees waiters.
  void abandon() {
    if (_result.isCompleted) return;
    _result.completeError(
      const LocalRuntimeException(
        'command_start_failed',
        'the guest command did not start',
      ),
    );
  }
}

/// One started run: its id, its event subscription and its completion future.
final class _RunHandle {
  _RunHandle({
    required this.runId,
    required this.subscription,
    required this.result,
    required IshNative native,
    // A run handle keeps the native seam private like its runtime does.
    // ignore: prefer_initializing_formals
  }) : _native = native;

  final int runId;
  final StreamSubscription<IshRunEvent> subscription;
  final Future<_CommandResult> result;
  final IshNative _native;
  bool _closed = false;

  /// Stops the guest command (SIGTERM, then SIGKILL) and releases the
  /// subscription. Idempotent.
  Future<void> cancel() async {
    try {
      await _native.cancel(runId);
    } on IshBridgeException {
      // Already gone; the exit event below settles it.
    }
    try {
      await result.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // The monitor force-finishes runaway runs; nothing else to wait for.
    } on LocalRuntimeException {
      // Never started.
    }
    await close();
  }

  /// Releases the event subscription after the run finished.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await subscription.cancel();
  }
}

/// The finished state of one guest command.
final class _CommandResult {
  const _CommandResult({
    required this.exitCode,
    required this.stdoutLines,
    required this.stderrLines,
  });

  final int exitCode;
  final List<String> stdoutLines;
  final List<String> stderrLines;

  String get stdout => stdoutLines.join('\n');
}

/// The sandbox file manager over the guest fakefs, through the bridge.
///
/// Every path is normalized and must stay inside `/root`; the native side
/// repeats the check after resolving symlinks, so a symlink inside the
/// sandbox cannot be used to reach the host filesystem.
final class _IshFileSystem implements LocalFileSystem {
  _IshFileSystem(this._native);

  final IshNative _native;

  @override
  Future<List<LocalFileEntry>> list(String path) async {
    final guestPath = _guestPath(path);
    final List<Map<String, Object?>> raw;
    try {
      raw = await _native.fsList(guestPath);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, guestPath);
    }
    final entries = <LocalFileEntry>[];
    for (final entry in raw) {
      final name = entry['name'];
      final entryPath = entry['path'];
      if (name is! String || name.isEmpty) continue;
      if (entryPath is! String || entryPath.isEmpty) continue;
      final modified = entry['modified'];
      entries.add(
        LocalFileEntry(
          name: name,
          path: entryPath,
          isDirectory: entry['isDirectory'] == true,
          size: _intValue(entry['size']) ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch(
            _intValue(modified) ?? 0,
            isUtc: true,
          ).toLocal(),
        ),
      );
    }
    entries.sort((LocalFileEntry a, LocalFileEntry b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  @override
  Future<String> readText(String path) async {
    final guestPath = _guestPath(path);
    try {
      return await _native.fsReadText(guestPath, maxBytes: 2 * 1024 * 1024);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, guestPath);
    }
  }

  @override
  Future<void> writeText(String path, String contents) async {
    final guestPath = _guestPath(path);
    try {
      await _native.fsWriteText(guestPath, contents);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, guestPath);
    }
  }

  @override
  Future<void> createDirectory(String path) async {
    final guestPath = _guestPath(path);
    try {
      await _native.fsMkdir(guestPath);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, guestPath);
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    final source = _guestPath(from);
    final target = _guestPath(to);
    if (source == target) return;
    try {
      await _native.fsRename(source, target);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, target);
    }
  }

  @override
  Future<void> delete(String path) async {
    final target = _guestPath(path);
    if (target == SandboxPaths.home) {
      throw FileSystemException('the sandbox itself cannot be deleted', path);
    }
    try {
      await _native.fsDelete(target);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, target);
    }
  }

  @override
  Future<void> importFile(File source, String directory) async {
    final folder = _guestPath(directory);
    try {
      await _native.fsMkdir(folder);
      await _native.fsImport(source.path, folder);
    } on IshBridgeException catch (error) {
      throw FileSystemException(error.message, folder);
    }
  }

  String _guestPath(String path) {
    final String normalized;
    try {
      normalized = SandboxPaths.normalize(path);
    } on ArgumentError catch (error) {
      throw FileSystemException('${error.message}', path);
    }
    if (normalized != SandboxPaths.home &&
        !SandboxPaths.isWithin(SandboxPaths.home, normalized)) {
      throw FileSystemException('path leaves the sandbox', path);
    }
    return normalized;
  }

  int? _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }
}
