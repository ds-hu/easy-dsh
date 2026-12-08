// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:path/path.dart' as p;

import 'android_native.dart';
import 'directory_files.dart';
import 'doc_tools.dart';
import 'download.dart';
import 'environment_patch.dart';
import 'guest_libraries.dart';
// The `dsh web: <url>` announcement parser and its log redaction are shared
// with the desktop runtime: the token in that URL is a process credential and
// must not reach a log line on any platform.
import 'host_process.dart'
    show
        DshWebAnnouncement,
        clippedLogLine,
        parseDshWebAnnouncement,
        redactDshWebLaunchToken,
        summarizeHostFailure;
import 'mirrors.dart';
import 'network.dart';
import 'npm_tree.dart';
import 'proot_command.dart';
import 'runtime.dart';
import 'ubuntu_release.dart';

/// The Android local deployment: a pinned Termux PRoot tracer over an Ubuntu
/// base root filesystem, with Node.js and `@deepseek-ai/dsh` installed inside.
///
/// Everything the app needs is in the APK already except the Ubuntu image and
/// the Node tarball, which are downloaded on demand into
/// `<app support>/downloads/`. PRoot itself is a third-party GPL binary in
/// `jniLibs/`; this class only executes it with `dart:io`'s `Process.start`
/// from the app's native library directory, which is why no extra native code
/// or plugin is involved.
///
/// Failures are thrown as [LocalRuntimeException] with stable codes the UI
/// localizes: `unsupported_platform`, `unsupported_arch`, `proot_missing`,
/// `proot_exec_denied`, `disk_full`, `release_index_failed`,
/// `rootfs_download_failed`, `rootfs_extract_failed`, `rootfs_missing`,
/// `apt_failed`, `node_download_failed`, `npm_failed`, `dsh_start_timeout`,
/// `distro_unknown`, `remove_failed`.
final class ProotRuntime implements LocalEnvironmentRuntime {
  /// Creates the runtime over [supportDirectory] (the app support directory,
  /// injectable for tests).
  ProotRuntime({
    required Directory supportDirectory,
    AndroidNative native = const ChannelAndroidNative(),
    HttpClient? httpClient,
  }) : _support = Directory(p.normalize(p.absolute(supportDirectory.path))),
       // The native and HTTP seams stay private; tests inject fakes here.
       // ignore: prefer_initializing_formals
       _native = native,
       // ignore: prefer_initializing_formals
       _httpClient = httpClient;

  /// The Ubuntu LTS series offered, newest first. The point release inside a
  /// series is discovered from the publisher, never hardcoded.
  static const List<String> _ltsSeries = <String>['26.04', '24.04', '22.04'];

  /// DSH's own Node.js floor; the newest LTS line must still meet it.
  static const String _minimumNodeVersion = '24.9.0';

  /// How long a second npm pass may take before the tree diet gives up.
  ///
  /// The plain install already gets 30 minutes. This pass only runs when the
  /// tree has a meaningful number of duplicate packages, and an interrupted
  /// pass is followed by an entry-point check plus a plain reinstall, so a
  /// slow device is never left with a half-reified tree.
  static const Duration _treeDietTimeout = Duration(minutes: 10);

  /// A first install downloads and extracts a lot; below this the runtime
  /// refuses before touching the network so the user sees `disk_full`, not a
  /// half-written rootfs.
  static const int _requiredFreeBytes = 600 * 1024 * 1024;

  final Directory _support;
  final AndroidNative _native;
  final HttpClient? _httpClient;

  AndroidNativeInfo? _nativeInfo;
  List<LocalDistroOption>? _cachedOptions;
  final Map<String, _UbuntuTarget> _releases = <String, _UbuntuTarget>{};
  Uri? _aptMirror;
  Uri? _npmRegistry;

  Process? _serverProcess;
  Process? _requestedStop;
  int? _serverExitCode;
  bool _legacyWorkspaceMoved = false;

  Directory get _rootfs => Directory(p.join(_support.path, 'rootfs'));
  Directory get _sandboxGuestDir => Directory(p.join(_rootfs.path, 'root'));
  Directory get _tmpDir => Directory(p.join(_support.path, 'tmp'));
  Directory get _downloadsDir => Directory(p.join(_support.path, 'downloads'));
  Directory get _stagingDir => Directory(p.join(_support.path, 'staging'));
  File get _readyMarker => File(p.join(_rootfs.path, '.easy-dsh-ready'));
  File get _baseMarker => File(p.join(_rootfs.path, '.easy-dsh-base'));

  @override
  LocalRuntimeKind get kind => LocalRuntimeKind.proot;

  @override
  String get platformLabel => 'Android';

  /// The newest discovered option, or the newest LTS series id before
  /// [distros] has run (the controller calls [distros] for the picker first).
  @override
  String get defaultDistroId => _cachedOptions?.first.id ?? 'ubuntu-26.04';

  @override
  Future<List<LocalDistroOption>> distros() async {
    final cached = _cachedOptions;
    if (cached != null) return cached;
    final native = await _nativeInfoOrNull();
    if (!Platform.isAndroid || native == null || !native.isComplete) {
      throw const LocalRuntimeException(
        'unsupported_platform',
        'Android native library directory is not available',
      );
    }
    final arch = UbuntuBaseArch.forAbi(native.abi!);
    if (arch == null) {
      throw LocalRuntimeException(
        'unsupported_arch',
        'Android ABI ${native.abi} has no Ubuntu base image',
      );
    }
    final targets = <_UbuntuTarget>[];
    Object? firstFailure;
    for (final series in _ltsSeries) {
      try {
        final target = await _discoverSeries(series, arch);
        if (target == null) continue;
        targets.add(target);
      } catch (error) {
        firstFailure ??= error;
      }
    }
    if (targets.isEmpty) {
      final detail = firstFailure is LocalRuntimeException
          ? firstFailure.detail
          : '$firstFailure';
      throw LocalRuntimeException('release_index_failed', detail);
    }
    targets.sort((a, b) {
      final bySeries = _compareVersions(b.release.series, a.release.series);
      if (bySeries != 0) return bySeries;
      return _compareVersions(b.release.version, a.release.version);
    });
    for (final target in targets) {
      _releases[target.id] = target;
    }
    final options = <LocalDistroOption>[
      for (final target in targets)
        LocalDistroOption(
          id: target.id,
          label: target.label,
          detail: target.detail,
        ),
    ];
    _cachedOptions = List<LocalDistroOption>.unmodifiable(options);
    return _cachedOptions!;
  }

  @override
  Future<LocalProbe> probe() async {
    final native = await _nativeInfoOrNull();
    if (!Platform.isAndroid) {
      return const LocalProbe(
        supported: false,
        unsupportedReason: 'unsupported_platform',
      );
    }
    if (native == null || (native.nativeLibraryDir ?? '').isEmpty) {
      return const LocalProbe(
        supported: false,
        unsupportedReason: 'proot_missing',
      );
    }
    final arch = UbuntuBaseArch.forAbi(native.abi ?? '');
    if (arch == null) {
      return const LocalProbe(
        supported: false,
        unsupportedReason: 'unsupported_arch',
      );
    }
    if (arch == UbuntuBaseArch.armhf) {
      // Node.js has no 32-bit ARM Linux build since v24, so the provisioning
      // could never satisfy DSH's >= 24.9 requirement. Say so instead of
      // downloading an image that cannot be used.
      return const LocalProbe(
        supported: false,
        unsupportedReason: 'unsupported_arch',
        arch: 'armhf',
      );
    }
    final missingLibraries = ProotLibraries.all
        .where(
          (name) => !File(p.join(native.nativeLibraryDir!, name)).existsSync(),
        )
        .toList();
    if (missingLibraries.isNotEmpty) {
      return LocalProbe(
        supported: false,
        unsupportedReason: 'proot_missing',
        arch: arch.label,
      );
    }
    final marker = await _readMarker();
    return LocalProbe(
      supported: true,
      rootfsReady: marker != null,
      distroLabel: _stringField(marker, 'label'),
      arch: arch.label,
      diskBytes: await _diskFreeBytes(),
      sandboxPath: SandboxPaths.home,
      // Recorded at install/update time, so showing it costs no guest boot.
      nodeVersion: _stringField(marker, 'node'),
    );
  }

  @override
  Future<void> install({
    required String distroId,
    bool withOffice = false,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    var step = LocalStep.runtime;
    try {
      final native = await _requireNative();
      final arch = _archFor(native);
      _emitStep(
        onEvent,
        LocalStep.runtime,
        LocalStepState.running,
        detail: 'Termux PRoot 5.1.107.92',
      );
      _verifyProotLibraries(native);
      ProotCommand.stageTalloc(native.nativeLibraryDir!, _tmpDir.path);
      await _ensureFreeSpace();
      _emitStep(
        onEvent,
        LocalStep.runtime,
        LocalStepState.done,
        detail: '${arch.label} · PRoot ready',
      );

      step = LocalStep.rootfs;
      final release = await _resolveRelease(distroId);
      final installedId = await _installedDistroId();
      final freshRootfs = installedId != release.id;
      if (freshRootfs) {
        _emitStep(
          onEvent,
          LocalStep.rootfs,
          LocalStepState.running,
          detail: release.fileName,
        );
        await _provisionRootfs(release, onEvent);
        _emitStep(
          onEvent,
          LocalStep.rootfs,
          LocalStepState.done,
          detail: '${release.label} · ${release.release.arch}',
        );
      } else {
        // Older versions could leave a rootfs whose guest resolver or apt
        // sources are broken; repair it even on an otherwise-cached install.
        await _patchRootfsEnvironment(
          _rootfs,
          arch: release.release.arch,
          step: LocalStep.rootfs,
          onEvent: onEvent,
        );
        _emitStep(
          onEvent,
          LocalStep.rootfs,
          LocalStepState.skipped,
          detail: '${release.label} already installed',
        );
      }

      step = LocalStep.base;
      // The marker alone is not enough: 0.3.0 could write it without
      // libatomic1, which leaves a rootfs whose Node.js cannot start. Check
      // the loader-visible library on every install so an existing
      // environment is repaired instead of failing the next step.
      final baseReady =
          await _baseMarker.exists() &&
          await guestHasLibrary(_rootfs, arch, nodeRuntimeLibraries.first);
      if (baseReady) {
        _emitStep(
          onEvent,
          LocalStep.base,
          LocalStepState.skipped,
          detail: 'base packages already installed',
        );
      } else {
        _emitStep(
          onEvent,
          LocalStep.base,
          LocalStepState.running,
          detail: 'apt-get ${androidBasePackages.join(' ')}',
        );
        await _provisionBase(native, onEvent);
        _emitStep(
          onEvent,
          LocalStep.base,
          LocalStepState.done,
          detail: androidBasePackages.join(', '),
        );
      }

      step = LocalStep.node;
      final installedNode = await _installedNodeVersion(native);
      String? nodeVersion = installedNode;
      if (installedNode != null && nodeVersionIsUsable(installedNode)) {
        _emitStep(
          onEvent,
          LocalStep.node,
          LocalStepState.skipped,
          detail: 'Node.js $installedNode already installed',
        );
      } else {
        _emitStep(
          onEvent,
          LocalStep.node,
          LocalStepState.running,
          detail: 'Node.js LTS (>= $_minimumNodeVersion)',
        );
        nodeVersion = await _provisionNode(arch, native, onEvent);
        _emitStep(
          onEvent,
          LocalStep.node,
          LocalStepState.done,
          detail: 'Node.js $nodeVersion',
        );
      }

      step = LocalStep.dsh;
      final existingDsh = freshRootfs
          ? null
          : await _installedDshVersion(native);
      String? dshVersion = existingDsh;
      if (existingDsh != null) {
        _emitStep(
          onEvent,
          LocalStep.dsh,
          LocalStepState.skipped,
          detail: '@deepseek-ai/dsh $existingDsh already installed',
        );
      } else {
        _emitStep(
          onEvent,
          LocalStep.dsh,
          LocalStepState.running,
          detail: '@deepseek-ai/dsh@latest',
        );
        dshVersion = await _provisionDsh(native, onEvent);
        _emitStep(
          onEvent,
          LocalStep.dsh,
          LocalStepState.done,
          detail: '@deepseek-ai/dsh $dshVersion',
        );
      }

      step = LocalStep.office;
      if (!withOffice) {
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.skipped,
          detail: 'not selected',
        );
      } else if (!freshRootfs && await _hasOfficeInstalled()) {
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.skipped,
          detail: 'already installed',
        );
      } else {
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.running,
          detail: docToolsSpec,
        );
        await _provisionOffice(native, onEvent);
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.done,
          detail: docToolsPackage,
        );
      }

      step = LocalStep.check;
      _emitStep(onEvent, LocalStep.check, LocalStepState.running);
      final version = await _installedDshVersion(native);
      if (version == null) {
        throw const LocalRuntimeException(
          'npm_failed',
          'dsh --version did not answer after install',
        );
      }
      dshVersion = version;
      // Cache what the check just learned (plus npm's bundled version, read
      // from the host file) so opening the app later costs no PRoot boot.
      await _writeMarkerVersions(
        node: nodeVersion,
        npm: await _installedNpmVersion(),
        dsh: dshVersion,
      );
      _emitStep(
        onEvent,
        LocalStep.check,
        LocalStepState.done,
        detail: 'dsh $version',
      );
    } on LocalRuntimeException catch (error) {
      _emitStep(
        onEvent,
        step,
        LocalStepState.failed,
        detail: error.detail ?? error.code,
      );
      rethrow;
    } catch (error) {
      final mapped = _asRuntimeError(error, _fallbackCode(step));
      _emitStep(
        onEvent,
        step,
        LocalStepState.failed,
        detail: mapped.detail ?? mapped.code,
      );
      throw mapped;
    }
  }

  @override
  Future<void> installOffice({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    final native = await _requireNative();
    if (!await _rootfsReady()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    _emitStep(
      onEvent,
      LocalStep.office,
      LocalStepState.running,
      detail: docToolsSpec,
    );
    try {
      await _provisionOffice(native, onEvent);
      _emitStep(
        onEvent,
        LocalStep.office,
        LocalStepState.done,
        detail: docToolsPackage,
      );
    } on LocalRuntimeException catch (error) {
      _emitStep(
        onEvent,
        LocalStep.office,
        LocalStepState.failed,
        detail: error.detail ?? error.code,
      );
      rethrow;
    } catch (error) {
      final mapped = _asRuntimeError(error, 'npm_failed');
      _emitStep(
        onEvent,
        LocalStep.office,
        LocalStepState.failed,
        detail: mapped.detail ?? mapped.code,
      );
      throw mapped;
    }
  }

  @override
  Future<void> updateDsh({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    final native = await _requireNative();
    if (!await _rootfsReady()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    for (final step in const [
      LocalStep.runtime,
      LocalStep.rootfs,
      LocalStep.base,
      LocalStep.node,
    ]) {
      _emitStep(
        onEvent,
        step,
        LocalStepState.skipped,
        detail: 'already installed',
      );
    }
    // A project install rebuilds the tree from the manifest, so npm prunes any
    // package the install did not ask for; whether the document tools were
    // there has to be read before DSH is reinstalled.
    final officeWasInstalled = await _hasOfficeInstalled();
    var step = LocalStep.dsh;
    _emitStep(
      onEvent,
      LocalStep.dsh,
      LocalStepState.running,
      detail: '@deepseek-ai/dsh@latest',
    );
    try {
      // The npm registry and the guest resolver are patched for existing
      // environments too, so an update does not inherit a broken deploy.
      await _patchRootfsEnvironment(
        _rootfs,
        arch: UbuntuBaseArch.forAbi(native.abi ?? '')?.label ?? 'arm64',
        step: LocalStep.dsh,
        onEvent: onEvent,
      );
      final version = await _provisionDsh(native, onEvent);
      final marker = await _readMarker();
      await _writeMarkerVersions(
        node: _stringField(marker, 'node'),
        npm: _stringField(marker, 'npm'),
        dsh: version,
      );
      _emitStep(
        onEvent,
        LocalStep.dsh,
        LocalStepState.done,
        detail: '@deepseek-ai/dsh $version',
      );
      // Restore the document tools the same update just pruned. They are the
      // user's choice, not part of DSH, so the step says why it runs.
      step = LocalStep.office;
      if (officeWasInstalled) {
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.running,
          detail: docToolsSpec,
        );
        await _provisionOffice(native, onEvent);
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.done,
          detail: docToolsPackage,
        );
      } else {
        _emitStep(
          onEvent,
          LocalStep.office,
          LocalStepState.skipped,
          detail: 'not installed',
        );
      }
      _emitStep(onEvent, LocalStep.check, LocalStepState.running);
      _emitStep(
        onEvent,
        LocalStep.check,
        LocalStepState.done,
        detail: 'dsh $version',
      );
    } on LocalRuntimeException catch (error) {
      _emitStep(
        onEvent,
        step,
        LocalStepState.failed,
        detail: error.detail ?? error.code,
      );
      rethrow;
    } catch (error) {
      final mapped = _asRuntimeError(error, 'npm_failed');
      _emitStep(
        onEvent,
        step,
        LocalStepState.failed,
        detail: mapped.detail ?? mapped.code,
      );
      throw mapped;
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
    final startup = Stopwatch()..start();
    // A second start must not leave a second dsh web holding the port.
    await stop();
    final stoppedMs = startup.elapsedMilliseconds;
    final native = await _requireNative();
    await _migrateLegacyWorkspace();
    if (!await _rootfsReady()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    await _sandboxGuestDir.create(recursive: true);
    await _tmpDir.create(recursive: true);
    // `dsh web` resolves its first default workspace with
    // `xdg-user-dir DOCUMENTS`; the guest needs the XDG Documents environment
    // before the server starts. Writing it and checking the package are host
    // file operations, so a normal start pays nothing here; an older rootfs
    // pays for one apt-get repair. Failures only log: the server itself still
    // runs, only DSH's automatic workspace is affected.
    await _prepareDocumentsEnvironment(native, onLog);
    ProotCommand.stageTalloc(native.nativeLibraryDir!, _tmpDir.path);
    final guestEnvironment = <String, String>{
      // Keep DSH's data inside the guest root, not on the host.
      'DSH_HOME': SandboxPaths.dshHome,
      ...environment,
    };
    // A stable port is the default, so the WebView keeps the same origin (and
    // with it the Harness's cookies and local storage) across app restarts. A
    // port that is already taken falls back to a free one.
    final startPort = await localStartPort(port);
    // Bind loopback only: the WebView is the only client, and the guest shares
    // the device's network namespace, so an all-interfaces bind would expose
    // the Harness on the LAN.
    final command =
        '/opt/dsh/bin/dsh web --no-open --port $startPort --host 127.0.0.1';
    final launch = ProotCommand.build(
      nativeLibraryDir: native.nativeLibraryDir!,
      rootfsDir: _rootfs.path,
      tmpDir: _tmpDir.path,
      guestCwd: SandboxPaths.home,
      command: command,
      environment: guestEnvironment,
    );
    final Process process;
    try {
      process = await Process.start(
        launch.argv.first,
        launch.argv.sublist(1),
        environment: launch.processEnvironment,
        workingDirectory: launch.workingDirectory,
      );
    } on ProcessException catch (error) {
      throw _prootProcessError(error);
    }
    _serverProcess = process;
    _serverExitCode = null;
    // The PRoot process exists from here on; the remaining start time is
    // `dsh web` booting inside the guest and printing its URL. Report it after
    // the handle is stored so a fast exit is still observed against the active
    // process.
    onStage?.call(LocalStartStage.booting);
    final spawnedMs = startup.elapsedMilliseconds;

    final announcement = Completer<DshWebAnnouncement>();
    void handleLine(String line) {
      // Redact before the line reaches the controller's in-memory log: the
      // printed URL carries the launch token, a process credential.
      onLog(redactDshWebLaunchToken(line));
      if (announcement.isCompleted) return;
      final parsed = parseDshWebAnnouncement(line);
      if (parsed != null) announcement.complete(parsed);
    }

    _pipeLines(process, handleLine);
    unawaited(_watchServerExit(process, onLog, onServerExit));

    // The printed URL is the readiness signal: `dsh web` prints it once it is
    // listening, so there is no extra HTTP round trip to wait for. Wait for
    // that line (or a failure) instead of polling a health endpoint.
    final stopwatch = Stopwatch()..start();
    while (!announcement.isCompleted) {
      final exitCode = _serverExitCode;
      if (exitCode != null) {
        onLog(
          '[dsh web exited before it was ready '
          '(${startup.elapsedMilliseconds} ms)]',
        );
        await stop();
        throw LocalRuntimeException(
          'dsh_start_timeout',
          'dsh web exited with code $exitCode before printing its URL',
        );
      }
      if (stopwatch.elapsed > const Duration(seconds: 90)) {
        onLog(
          '[dsh web did not print its URL after '
          '${startup.elapsedMilliseconds} ms]',
        );
        await stop();
        throw const LocalRuntimeException(
          'dsh_start_timeout',
          'dsh web did not print its URL',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final announced = await announcement.future;
    final readyMs = startup.elapsedMilliseconds;
    // The one line that makes a cold start measurable on a real phone,
    // including how much of it was the guest boot rather than host setup.
    onLog(
      '[dsh web ready in $readyMs ms '
      '(stop $stoppedMs ms, spawn ${spawnedMs - stoppedMs} ms, '
      'boot ${readyMs - spawnedMs} ms)]',
    );
    return LocalServer(
      port: announced.port,
      uri: announced.uri,
      launchToken: announced.token,
      pid: process.pid,
    );
  }

  @override
  Future<void> stop() async {
    final process = _serverProcess;
    _serverExitCode = null;
    if (process == null) return;
    // Remember which handle the user asked to stop: the exit watcher must skip
    // onServerExit for this process even though the handle is deliberately
    // kept until the kill resolves (so a timeout can be retried).
    _requestedStop = process;
    try {
      // The default signal is SIGTERM: let PRoot stop its traced tree.
      process.kill();
    } on ProcessException {
      // Already gone.
    }
    try {
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 5),
      );
      // The exit watcher and this stop race on the same future. Record the
      // code here too: if stop wins, the start loop still sees that its
      // process died instead of waiting out the 90-second boot timeout.
      _serverExitCode ??= exitCode;
      _serverProcess = null;
      _requestedStop = null;
      return;
    } on TimeoutException {
      // PRoot did not stop the traced tree politely; force it.
    }
    try {
      process.kill(ProcessSignal.sigkill);
    } on ProcessException {
      _serverProcess = null;
      _requestedStop = null;
      return;
    }
    try {
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 3),
      );
      _serverExitCode ??= exitCode;
      _serverProcess = null;
      _requestedStop = null;
    } on TimeoutException {
      // Keep the handle: the next stop retries it instead of pretending the
      // child is gone and leaving an untracked process behind.
    }
  }

  @override
  Future<void> stopAdoptedServer(int pid) async {
    if (pid <= 0) return;
    try {
      Process.killPid(pid);
    } on Object {
      // Already gone, or the pid belongs to something we cannot signal.
    }
    // Give PRoot a moment to take its traced tree down, then force it. The
    // record is only adopted when its port answered, so this is the same
    // process this runtime would have held.
    for (var attempt = 0; attempt < 25; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!await _processExists(pid)) return;
    }
    try {
      Process.killPid(pid, ProcessSignal.sigkill);
    } on Object {
      // Nothing else Dart can do; a later stop or start will try again.
    }
  }

  Future<bool> _processExists(int pid) async {
    // Android is Linux under the hood and does expose /proc; Platform.isLinux
    // is false there, which would skip the SIGKILL escalation entirely.
    if (!Platform.isLinux && !Platform.isAndroid) return false;
    try {
      return await Directory('/proc/$pid').exists();
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<LocalVersions> versions() async {
    final native = await _nativeInfoOrNull();
    final arch = UbuntuBaseArch.forAbi(native?.abi ?? '');
    if (native == null || !native.isComplete || !await _rootfsReady()) {
      return LocalVersions(arch: arch?.label);
    }
    // The ready marker records versions at install time, so the common path is
    // a host file read: no PRoot boot watches the user wait for the UI.
    final marker = await _readMarker();
    final node = _stringField(marker, 'node');
    final npm = _stringField(marker, 'npm');
    final dsh = _stringField(marker, 'dsh');
    final rootfs = _stringField(marker, 'label');
    final officeInstalled = await _hasOfficeInstalled();
    if (node != null && npm != null && dsh != null) {
      return LocalVersions(
        node: node,
        npm: npm,
        dsh: dsh,
        rootfs: rootfs,
        arch: arch?.label,
        officeInstalled: officeInstalled,
      );
    }
    // A deployment installed by an older version has no versions in its
    // marker; read all three in one guest launch and remember them.
    final probed = await _probeVersions(native);
    final merged = LocalVersions(
      node: node ?? probed.node,
      npm: npm ?? probed.npm,
      dsh: dsh ?? probed.dsh,
      rootfs: rootfs,
      arch: arch?.label,
      officeInstalled: officeInstalled,
    );
    await _writeMarkerVersions(
      node: merged.node,
      npm: merged.npm,
      dsh: merged.dsh,
    );
    return merged;
  }

  /// Reads all three installed versions with one guest launch. Every command
  /// substitution is quoted, so a missing binary prints an empty value instead
  /// of failing the whole probe.
  Future<LocalVersions> _probeVersions(AndroidNativeInfo native) async {
    try {
      final result = await _runGuest(
        native,
        command:
            "printf 'node=%s\\nnpm=%s\\ndsh=%s\\n' "
            '"\$(/opt/node/bin/node --version 2>/dev/null)" '
            '"\$(/opt/node/bin/npm --version 2>/dev/null)" '
            '"\$(/opt/dsh/bin/dsh --version 2>/dev/null)"',
        failureCode: 'node_download_failed',
        timeout: const Duration(seconds: 90),
      );
      final values = <String, String>{};
      for (final line in result.stdout) {
        final separator = line.indexOf('=');
        if (separator <= 0) continue;
        final value = line.substring(separator + 1).trim();
        if (value.isNotEmpty) {
          values[line.substring(0, separator).trim()] = value;
        }
      }
      return LocalVersions(
        node: values['node'],
        npm: values['npm'],
        dsh: values['dsh'],
      );
    } on LocalRuntimeException {
      return const LocalVersions();
    }
  }

  /// Caches version facts in the ready marker; [versions] then answers from
  /// disk. Partial answers are not written, so a half-provisioned rootfs keeps
  /// retrying instead of caching nulls.
  Future<void> _writeMarkerVersions({
    String? node,
    String? npm,
    String? dsh,
  }) async {
    if (node == null || npm == null || dsh == null) return;
    final marker = await _readMarker();
    if (marker == null) return;
    marker['node'] = node;
    marker['npm'] = npm;
    marker['dsh'] = dsh;
    try {
      await _readyMarker.writeAsString(jsonEncode(marker), flush: true);
    } on FileSystemException {
      // The cache is optional; versions() falls back to one guest probe.
    }
  }

  /// Moves files from the 0.3.2 `workspace/` directory inside the rootfs into
  /// the guest home `/root` (host side `rootfs/root/`).
  ///
  /// The move happens on the host, before the guest starts, so `dsh web` sees
  /// the same files in its new working directory. Existing names win and
  /// failures leave the legacy files untouched.
  Future<void> _migrateLegacyWorkspace() async {
    if (_legacyWorkspaceMoved) return;
    _legacyWorkspaceMoved = true;
    final legacy = Directory(p.join(_rootfs.path, 'workspace'));
    if (!await legacy.exists()) return;
    await _sandboxGuestDir.create(recursive: true);
    await for (final entity in legacy.list()) {
      final target = p.join(_sandboxGuestDir.path, p.basename(entity.path));
      if (await FileSystemEntity.type(target) !=
          FileSystemEntityType.notFound) {
        continue;
      }
      try {
        await entity.rename(target);
      } on FileSystemException {
        // Leave it where it is; the app never deletes legacy files.
      }
    }
  }

  /// Provides the guest's XDG Documents environment before `dsh web` starts.
  ///
  /// On Linux DSH resolves its first-use default workspace with
  /// `xdg-user-dir DOCUMENTS` and refuses a missing answer or `$HOME`.
  /// `/root/.config/user-dirs.dirs` and `/root/Documents` are written from the
  /// host (a PRoot rootfs is a plain directory), and the installed binary is
  /// checked with a host file test, so a normal start runs no extra guest
  /// command. A rootfs whose base packages predate `xdg-user-dirs` is repaired
  /// once with apt-get.
  ///
  /// Best effort: a failure is logged and left alone. The server still starts;
  /// only DSH's automatic workspace creation is affected.
  Future<void> _prepareDocumentsEnvironment(
    AndroidNativeInfo native,
    void Function(String line) onLog,
  ) async {
    try {
      await GuestDocuments.writeInto(_sandboxGuestDir);
    } on Object catch (error) {
      onLog('[could not write the XDG Documents environment: $error]');
    }
    if (_hostHasDocumentsTool()) return;
    onLog(
      '[xdg-user-dirs missing; repairing the environment once with '
      'apt-get install]',
    );
    try {
      final result = await _runGuest(
        native,
        command:
            'DEBIAN_FRONTEND=noninteractive '
            'apt-get -o DPkg::Lock::Timeout=60 -o Acquire::Retries=3 '
            'install -y --no-install-recommends ${GuestDocuments.package}',
        failureCode: 'apt_failed',
        timeout: const Duration(minutes: 3),
        onLine: onLog,
      );
      if (result.exitCode != 0) {
        onLog(
          '[xdg-user-dirs install failed with code ${result.exitCode}; '
          'DSH may not create its default workspace]',
        );
      } else if (!_hostHasDocumentsTool()) {
        onLog(
          '[xdg-user-dir is still missing after apt-get; '
          'DSH may not create its default workspace]',
        );
      }
    } on Object catch (error) {
      onLog(
        '[xdg-user-dirs install failed: $error; '
        'DSH may not create its default workspace]',
      );
    }
  }

  /// Whether the extracted rootfs already contains the `xdg-user-dir` binary.
  ///
  /// The rootfs is a host directory, so this is instant and needs no PRoot
  /// start; `GuestDocuments.probeCommand` is the guest-side equivalent. Both
  /// the usrmerge and the plain `/bin` layouts are checked.
  bool _hostHasDocumentsTool() {
    for (final root in <String>['usr/bin', 'usr/local/bin', 'bin']) {
      if (File(p.join(_rootfs.path, root, 'xdg-user-dir')).existsSync()) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<LocalFileSystem> files() async {
    if (!await _rootfsReady()) {
      throw const LocalRuntimeException(
        'rootfs_missing',
        'install the local deployment first',
      );
    }
    await _migrateLegacyWorkspace();
    await _sandboxGuestDir.create(recursive: true);
    // The guest runs as root, so home is the sandbox root the UI shows; the
    // file system refuses '..' and symlink escapes.
    return DirectoryFileSystem(
      root: _sandboxGuestDir,
      guestRoot: SandboxPaths.home,
    );
  }

  @override
  Future<void> remove() async {
    await stop();
    FileSystemException? failure;
    for (final directory in <Directory>[
      _rootfs,
      // An interrupted rootfs swap may leave the previous tree behind.
      Directory('${_rootfs.path}.old'),
      _tmpDir,
      _downloadsDir,
      _stagingDir,
    ]) {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) {
      throw LocalRuntimeException('remove_failed', failure.message);
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
  }

  // ---------------------------------------------------------------- discovery

  Future<AndroidNativeInfo?> _nativeInfoOrNull() async {
    final cached = _nativeInfo;
    if (cached != null) return cached;
    try {
      final info = await _native.resolve();
      // An incomplete snapshot (library dir not ready yet, say) must not be
      // frozen for the session; only a usable one is worth caching.
      if (info.isComplete) _nativeInfo = info;
      return info;
    } catch (_) {
      return null;
    }
  }

  Future<AndroidNativeInfo> _requireNative() async {
    final info = await _nativeInfoOrNull();
    if (!Platform.isAndroid || info == null || !info.isComplete) {
      throw const LocalRuntimeException(
        'unsupported_platform',
        'the PRoot runtime only exists in the Android build',
      );
    }
    final arch = UbuntuBaseArch.forAbi(info.abi!);
    if (arch == null) {
      throw LocalRuntimeException(
        'unsupported_arch',
        'Android ABI ${info.abi} has no Ubuntu base image',
      );
    }
    if (arch == UbuntuBaseArch.armhf) {
      throw const LocalRuntimeException(
        'unsupported_arch',
        'Node.js has no 32-bit ARM Linux build since v24, so a local '
            'deployment needs a 64-bit device',
      );
    }
    _verifyProotLibraries(info);
    return info;
  }

  UbuntuBaseArch _archFor(AndroidNativeInfo native) {
    final arch = UbuntuBaseArch.forAbi(native.abi ?? '');
    if (arch == null) {
      throw LocalRuntimeException(
        'unsupported_arch',
        'Android ABI ${native.abi} has no Ubuntu base image',
      );
    }
    return arch;
  }

  void _verifyProotLibraries(AndroidNativeInfo native) {
    final directory = native.nativeLibraryDir;
    if (directory == null || directory.isEmpty) {
      throw const LocalRuntimeException(
        'proot_missing',
        'the native library directory is not available',
      );
    }
    final missing = <String>[
      for (final name in ProotLibraries.all)
        if (!File(p.join(directory, name)).existsSync()) name,
    ];
    if (missing.isNotEmpty) {
      throw LocalRuntimeException(
        'proot_missing',
        'missing ${missing.join(', ')}',
      );
    }
  }

  Future<_UbuntuTarget?> _discoverSeries(
    String series,
    UbuntuBaseArch arch,
  ) async {
    // Discovery uses the same mirror hosts as the archive download: a phone
    // that cannot open cdimage.ubuntu.com still gets a working list.
    final bases = ubuntuReleaseBases(series);
    final listing = await firstFetched(
      bases,
      fetch: (uri) => _fetchText(
        uri,
        'release_index_failed',
        timeout: const Duration(seconds: 10),
      ),
    );
    if (listing == null) {
      throw const LocalRuntimeException(
        'release_index_failed',
        'no Ubuntu release index is reachable',
      );
    }
    final sha256 = await firstFetched(
      <Uri>[
        listing.$1.resolve('SHA256SUMS'),
        for (final base in bases)
          if (base != listing.$1) base.resolve('SHA256SUMS'),
      ],
      fetch: (uri) => _fetchText(
        uri,
        'release_index_failed',
        timeout: const Duration(seconds: 10),
      ),
    );
    if (sha256 == null) {
      throw const LocalRuntimeException(
        'release_index_failed',
        'no SHA256SUMS is reachable',
      );
    }
    final sums = parseSha256Sums(sha256.$2);
    // parseUbuntuBaseDirectory hands back an unmodifiable list; sorting it in
    // place threw UnsupportedError and made every Android deployment fail on
    // its first frame. Copy first.
    final releases = <UbuntuRelease>[
      ...parseUbuntuBaseDirectory(listing.$2, arch: arch.label, series: series),
    ]..sort((a, b) => _compareVersions(b.version, a.version));
    for (final release in releases) {
      final fileName = release.download.pathSegments.last;
      final digest = sums[fileName];
      if (digest == null) continue;
      return _UbuntuTarget(
        release: release,
        fileName: fileName,
        sha256: digest,
      );
    }
    return null;
  }

  Future<_UbuntuTarget> _resolveRelease(String distroId) async {
    final cached = _releases[distroId];
    if (cached != null) return cached;
    await distros();
    final exact = _releases[distroId];
    if (exact != null) return exact;
    // Before discovery `defaultDistroId` names a series (`ubuntu-26.04`);
    // accept that form and any point release inside the series.
    const prefix = 'ubuntu-';
    if (distroId.startsWith(prefix)) {
      final wanted = distroId.substring(prefix.length);
      final matches =
          _releases.values
              .where(
                (target) =>
                    target.release.series == wanted ||
                    target.release.version == wanted,
              )
              .toList()
            ..sort(
              (a, b) => _compareVersions(b.release.version, a.release.version),
            );
      if (matches.isNotEmpty) return matches.first;
      // The stored default is a series id; if that series was not published
      // today, use the newest option that was discovered instead of failing.
      final options = _cachedOptions;
      if (options != null && options.isNotEmpty) {
        final fallback = _releases[options.first.id];
        if (fallback != null) return fallback;
      }
    }
    throw LocalRuntimeException('distro_unknown', distroId);
  }

  Future<String> _fetchText(
    Uri uri,
    String failureCode, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      return await fetchText(uri, timeout: timeout);
    } on TextFetchException catch (error) {
      throw LocalRuntimeException(failureCode, error.problem);
    }
  }

  /// Removes duplicate URIs while preserving order.
  List<Uri> _uniqueUris(List<Uri> uris) {
    final seen = <String>{};
    return <Uri>[
      for (final uri in uris)
        if (seen.add(uri.toString())) uri,
    ];
  }

  /// Orders two release versions (`26.04.1`, `26.04`) newest last.
  int _compareVersions(String a, String b) {
    final left = SemanticVersion.tryParse(a);
    final right = SemanticVersion.tryParse(b);
    if (left != null && right != null) return left.compareTo(right);
    return a.compareTo(b);
  }

  // ------------------------------------------------------------- provisioning

  Future<void> _ensureFreeSpace() async {
    final free = await _diskFreeBytes();
    if (free == null || free >= _requiredFreeBytes) return;
    throw LocalRuntimeException(
      'disk_full',
      '${approximateSize(free)} free, '
          '${approximateSize(_requiredFreeBytes)} needed',
    );
  }

  Future<int?> _diskFreeBytes() async {
    try {
      final result = await Process.run('df', <String>[
        '-P',
        '-k',
        _support.path,
      ]).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return null;
      final Object? output = result.stdout;
      if (output is! String) return null;
      final lines = const LineSplitter().convert(output);
      if (lines.length < 2) return null;
      final fields = lines.last.trim().split(RegExp(r'\s+'));
      if (fields.length < 4) return null;
      final availableKilobytes = int.tryParse(fields[3]);
      return availableKilobytes == null ? null : availableKilobytes * 1024;
    } catch (_) {
      return null;
    }
  }

  Future<void> _provisionRootfs(
    _UbuntuTarget release,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    await _downloadsDir.create(recursive: true);
    final archive = File(
      p.join(
        _downloadsDir.path,
        '${release.id}-${release.release.arch}.tar.gz',
      ),
    );
    var verified = false;
    if (await archive.exists()) {
      verified = await verifySha256(archive, release.sha256);
      if (!verified) await archive.delete();
    }
    if (!verified) {
      final mirrors = await _orderedRootfsMirrors(release.release.download);
      var lastEmit = 0;
      Object? lastFailure;
      var downloaded = false;
      for (final mirror in mirrors) {
        try {
          await downloadToFile(
            mirror,
            archive,
            expectedSha256: release.sha256,
            client: _httpClient,
            onProgress: (received, total) {
              final now = DateTime.now().millisecondsSinceEpoch;
              if (now - lastEmit < 250) return;
              lastEmit = now;
              final fraction = total == null || total <= 0
                  ? null
                  : (received / total).clamp(0.0, 1.0).toDouble();
              _emitStep(
                onEvent,
                LocalStep.rootfs,
                LocalStepState.running,
                fraction: fraction,
                detail:
                    '${_megabytes(received)} / '
                    '${total == null ? '?' : _megabytes(total)}',
              );
            },
          );
          downloaded = true;
          break;
        } on Object catch (error) {
          // A blocked or failing mirror must not end the deployment; the next
          // candidate carries the same checksum-verified archive.
          lastFailure = error;
        }
      }
      if (!downloaded) {
        if (lastFailure is DownloadChecksumException) {
          throw LocalRuntimeException(
            'rootfs_download_failed',
            'SHA-256 mismatch for ${release.fileName}: '
                'expected ${lastFailure.expected}',
          );
        }
        throw LocalRuntimeException(
          'rootfs_download_failed',
          lastFailure == null ? 'no mirror answered' : '$lastFailure',
        );
      }
    }

    final staging = Directory(p.join(_stagingDir.path, 'rootfs'));
    await _deleteIfExists(staging);
    try {
      await staging.create(recursive: true);
      await extractTarGz(archive, staging);
    } catch (error) {
      await _deleteIfExists(staging);
      throw _asRuntimeError(error, 'rootfs_extract_failed');
    }
    final shell = File(p.join(staging.path, 'bin', 'sh'));
    if (!await shell.exists()) {
      await _deleteIfExists(staging);
      throw const LocalRuntimeException(
        'rootfs_extract_failed',
        'the Ubuntu base archive did not contain /bin/sh',
      );
    }
    // The image is patched before its ready marker is written, so a rootfs
    // that probe() reports as ready already has a working resolver, mirrors
    // and Android network groups.
    await _patchRootfsEnvironment(
      staging,
      arch: release.release.arch,
      step: LocalStep.rootfs,
      onEvent: onEvent,
    );
    for (final name in <String>['dev', 'proc', 'sys']) {
      await Directory(p.join(staging.path, name)).create(recursive: true);
    }
    // The ready marker is written only after the extraction, resolv.conf and
    // directories all succeeded; probe() trusts it, so a partial extraction
    // must never produce it.
    await File(p.join(staging.path, '.easy-dsh-ready')).writeAsString(
      jsonEncode(<String, String>{
        'id': release.id,
        'label': release.label,
        'series': release.release.series,
        'arch': release.release.arch,
        'installedAt': utcNow().toIso8601String(),
      }),
      flush: true,
    );

    final backup = Directory('${_rootfs.path}.old');
    await _deleteIfExists(backup);
    if (await _rootfs.exists()) await _rootfs.rename(backup.path);
    try {
      await staging.rename(_rootfs.path);
    } catch (error) {
      // Put the previous environment back; a failed swap must not leave the
      // user without a rootfs when one existed.
      if (await backup.exists() && !await _rootfs.exists()) {
        await backup.rename(_rootfs.path);
      }
      await _deleteIfExists(staging);
      throw _asRuntimeError(error, 'rootfs_extract_failed');
    }
    await _deleteIfExists(backup);
    await _deleteIfExists(_stagingDir);
  }

  /// Downloads the rootfs from the official host or a nearby mirror.
  ///
  /// The mirrors carry the same file, so the digest from the official
  /// `SHA256SUMS` stays authoritative. Probing first means a blocked host
  /// does not burn a full connection timeout before the mirror is tried.
  Future<List<Uri>> _orderedRootfsMirrors(Uri official) async {
    final mirrors = ubuntuRootfsMirrors(official);
    final fastest = await firstReachable(mirrors, probe: _probeUri);
    return <Uri>[
      ?fastest,
      for (final mirror in mirrors)
        if (mirror != fastest) mirror,
    ];
  }

  /// Prepares one extracted rootfs for the guest network and returns what was
  /// written.
  ///
  /// Runs for every deployment, including one that only failed at apt in an
  /// older version of the app, so a retry repairs an existing rootfs instead
  /// of downloading it again.
  Future<GuestPatch> _patchRootfsEnvironment(
    Directory rootfs, {
    required String arch,
    required LocalStep step,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    final codename = await ubuntuCodename(rootfs);
    final mirror = await _selectAptMirror(codename, arch);
    final dnsServers = guestDnsServers(
      systemServers: await _systemDnsServers(),
    );
    final patch = await patchGuestEnvironment(
      rootfs,
      dnsServers: dnsServers,
      aptMirror: mirror,
    );
    _emitLog(
      onEvent,
      step,
      'guest network: DNS ${patch.dnsServers.join(', ')}'
      '${patch.aptMirror == null ? '' : ' · apt ${patch.aptMirror!.host}'}',
    );
    return patch;
  }

  /// Picks the fastest apt mirror for [codename], or null when none answers.
  ///
  /// A null answer keeps the image's own sources; the resolver patch alone
  /// may already be enough, and apt reports a useful error if it is not.
  Future<Uri?> _selectAptMirror(String? codename, String arch) async {
    final cached = _aptMirror;
    if (cached != null) return cached;
    final release = codename?.trim();
    if (release == null || release.isEmpty) return null;
    final bases = ubuntuAptMirrors(arch);
    final probes = <String, Uri>{
      for (final base in bases)
        base.resolve('dists/$release/Release').toString(): base,
    };
    final winner = await firstReachable(
      probes.keys.map(Uri.parse).toList(growable: false),
      probe: _probeAptUri,
    );
    if (winner == null) return null;
    return _aptMirror = probes[winner.toString()];
  }

  /// Picks the fastest npm registry that already knows `@deepseek-ai/dsh`.
  ///
  /// A plain `/‑/ping` is not enough: npmmirror answers it even when the
  /// package has never been synchronised, and the install would then fail. The
  /// package document has to answer before the mirror is used; null means npm
  /// keeps its default registry.
  Future<Uri?> _selectNpmRegistry() async {
    final cached = _npmRegistry;
    if (cached != null) return cached;
    final bases = npmRegistryMirrors();
    final found = await firstFetched(<Uri>[
      for (final base in bases) base.resolve('@deepseek-ai%2Fdsh'),
    ], fetch: (uri) => fetchText(uri, timeout: const Duration(seconds: 10)));
    if (found == null) return null;
    final package = found.$1;
    for (final base in bases) {
      if (package.toString().startsWith(base.toString())) {
        return _npmRegistry = base;
      }
    }
    return null;
  }

  /// Whether an apt mirror serves [uri] over plain HTTP without a redirect.
  ///
  /// The first `apt-get update` runs before `ca-certificates` is installed,
  /// so a mirror that rewrites `http` to `https` would fail then. A ranged
  /// GET is used instead of HEAD because some mirrors reject HEAD.
  Future<bool> _probeAptUri(Uri uri) async {
    final owned = _httpClient == null;
    final client = _httpClient ?? HttpClient();
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok ||
          response.statusCode == HttpStatus.partialContent;
    } on Object {
      return false;
    } finally {
      if (owned) client.close(force: true);
    }
  }

  /// Whether [uri] answers with a success status. Used only to order mirrors.
  Future<bool> _probeUri(Uri uri) async {
    final owned = _httpClient == null;
    final client = _httpClient ?? HttpClient();
    try {
      final request = await client
          .headUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.followRedirects = true;
      request.maxRedirects = 4;
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 400;
    } on Object {
      return false;
    } finally {
      if (owned) client.close(force: true);
    }
  }

  /// The phone's own resolvers, when Android still exposes them as properties.
  ///
  /// Best effort: modern Android usually leaves `net.dns*` empty, in which
  /// case the public resolver list is the whole answer.
  Future<List<String>> _systemDnsServers() async {
    final servers = <String>[];
    for (final property in <String>['net.dns1', 'net.dns2']) {
      try {
        final result = await Process.run('/system/bin/getprop', <String>[
          property,
        ]).timeout(const Duration(milliseconds: 1500));
        final value = (result.stdout as String).trim();
        if (value.isNotEmpty) servers.add(value);
      } on Object {
        // getprop may be missing or blocked; public resolvers cover it.
      }
    }
    return servers;
  }

  Future<void> _provisionBase(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    // A deployment that failed in an earlier version keeps its rootfs; repair
    // the resolver and sources before apt runs again.
    final arch = UbuntuBaseArch.forAbi(native.abi ?? '');
    await _patchRootfsEnvironment(
      _rootfs,
      arch: arch?.label ?? 'arm64',
      step: LocalStep.base,
      onEvent: onEvent,
    );
    final packages = androidBasePackages.join(' ');
    final command =
        'set -e\n'
        'export DEBIAN_FRONTEND=noninteractive\n'
        'apt-get -o DPkg::Lock::Timeout=60 -o Acquire::Retries=3 update\n'
        'apt-get -o DPkg::Lock::Timeout=60 -o Acquire::Retries=3 '
        'install -y --no-install-recommends $packages\n';
    final result = await _runGuest(
      native,
      command: command,
      failureCode: 'apt_failed',
      onLine: (line) => _emitLog(onEvent, LocalStep.base, line),
    );
    if (result.exitCode != 0) {
      throw LocalRuntimeException(
        'apt_failed',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stderr: result.stderr,
          stdout: result.stdout,
        ),
      );
    }
    await _baseMarker.writeAsString(
      '$packages\n${utcNow().toIso8601String()}\n',
      flush: true,
    );
  }

  Future<String> _provisionNode(
    UbuntuBaseArch arch,
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    final nodeArch = arch.nodeArch;
    if (nodeArch == null) {
      throw const LocalRuntimeException(
        'node_download_failed',
        'Node.js has no 32-bit ARM Linux build since v24',
      );
    }
    // Node.js publishes the same dist tree on nodejs.org, Tsinghua and
    // npmmirror; the first reachable one serves the index and the archive.
    final found = await firstFetched(<Uri>[
      for (final base in nodeDistMirrors()) base.resolve('index.json'),
    ], fetch: (uri) => fetchText(uri, timeout: const Duration(seconds: 12)));
    if (found == null) {
      throw const LocalRuntimeException(
        'node_download_failed',
        'no Node.js mirror is reachable',
      );
    }
    final (indexUri, indexJson) = found;
    final release = pickLatestLtsNode(
      indexJson,
      platform: 'linux',
      arch: nodeArch,
    );
    if (release == null || !nodeVersionIsUsable(release.version)) {
      throw LocalRuntimeException(
        'node_download_failed',
        'no Node.js LTS >= $_minimumNodeVersion for linux-$nodeArch',
      );
    }
    final fileName = release.download.pathSegments.last;
    final mirrorBase = indexUri.resolve('${release.version}/');
    final downloads = _uniqueUris(<Uri>[
      mirrorBase.resolve(fileName),
      release.download,
    ]);
    final checksums = _uniqueUris(<Uri>[
      mirrorBase.resolve('SHASUMS256.txt'),
      release.checksums,
    ]);
    String? digest;
    for (final checksum in checksums) {
      try {
        final shasums = await fetchText(
          checksum,
          timeout: const Duration(seconds: 12),
        );
        digest = parseSha256Sums(shasums)[fileName];
      } on Object {
        continue;
      }
      if (digest != null) break;
    }
    if (digest == null) {
      throw LocalRuntimeException(
        'node_download_failed',
        '$fileName is missing from SHASUMS256.txt',
      );
    }
    await _downloadsDir.create(recursive: true);
    final archive = File(p.join(_downloadsDir.path, fileName));
    var verified = false;
    if (await archive.exists()) {
      verified = await verifySha256(archive, digest);
      if (!verified) await archive.delete();
    }
    if (!verified) {
      var lastEmit = 0;
      Object? lastFailure;
      var downloaded = false;
      for (final mirror in downloads) {
        try {
          await downloadToFile(
            mirror,
            archive,
            expectedSha256: digest,
            client: _httpClient,
            onProgress: (received, total) {
              final now = DateTime.now().millisecondsSinceEpoch;
              if (now - lastEmit < 250) return;
              lastEmit = now;
              final fraction = total == null || total <= 0
                  ? null
                  : (received / total).clamp(0.0, 1.0).toDouble();
              _emitStep(
                onEvent,
                LocalStep.node,
                LocalStepState.running,
                fraction: fraction,
                detail:
                    'Node.js ${release.version} · '
                    '${_megabytes(received)} / '
                    '${total == null ? '?' : _megabytes(total)}',
              );
            },
          );
          downloaded = true;
          break;
        } on Object catch (error) {
          lastFailure = error;
        }
      }
      if (!downloaded) {
        if (lastFailure is DownloadChecksumException) {
          throw LocalRuntimeException(
            'node_download_failed',
            'SHA-256 mismatch for $fileName',
          );
        }
        throw LocalRuntimeException(
          'node_download_failed',
          lastFailure == null ? 'no Node.js mirror answered' : '$lastFailure',
        );
      }
    }

    final staging = Directory(p.join(_stagingDir.path, 'node'));
    await _deleteIfExists(staging);
    try {
      await staging.create(recursive: true);
      await extractTarGz(archive, staging);
    } catch (error) {
      await _deleteIfExists(staging);
      throw _asRuntimeError(error, 'node_download_failed');
    }
    final top = await _onlyDirectory(staging);
    if (top == null) {
      await _deleteIfExists(staging);
      throw const LocalRuntimeException(
        'node_download_failed',
        'the Node.js archive layout is not the expected single directory',
      );
    }
    final target = Directory(p.join(_rootfs.path, 'opt', 'node'));
    await _deleteIfExists(target);
    await target.parent.create(recursive: true);
    await top.rename(target.path);
    await _deleteIfExists(staging);

    for (final name in <String>['node', 'npm', 'npx']) {
      await _linkGuestBinary('/usr/local/bin/$name', '/opt/node/bin/$name');
    }
    // Run it inside the guest: the host cannot execute the guest binary, and
    // this proves PRoot, the loader and the extracted tree all work. The
    // failure detail carries the loader's own message: a tarball that cannot
    // find libatomic.so.1 exits 127 with an empty stdout, which a bare "no
    // version" message hid on devices.
    final probe = await _runGuest(
      native,
      command: '/opt/node/bin/node --version',
      failureCode: 'node_download_failed',
      timeout: const Duration(seconds: 120),
    );
    final version = probe.exitCode == 0 ? probe.firstStdoutLine : null;
    if (version == null || !nodeVersionIsUsable(version)) {
      final problem = summarizeHostFailure(
        exitCode: probe.exitCode,
        stderr: probe.stderr,
        stdout: probe.stdout,
      );
      final reason = probe.exitCode != 0
          ? 'exit ${probe.exitCode}: $problem'
          : 'unexpected output ${probe.firstStdoutLine ?? 'nothing'}';
      throw LocalRuntimeException(
        'node_download_failed',
        'node --version failed ($reason)',
      );
    }
    return version;
  }

  Future<String> _provisionDsh(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    final registries = await _npmRegistries();
    await _prepareDshProject(onEvent);
    await _npmInstall(
      native,
      onEvent,
      registries: registries,
      packages: const <String>['@deepseek-ai/dsh@latest'],
      timeout: const Duration(minutes: 30),
    );
    await _ensureDshEntry();
    // Check the entry itself, not what it points at: npm may create an
    // absolute symlink such as /opt/dsh/lib/..., which only resolves inside
    // the guest. Following it from the host would report a working install as
    // missing.
    final dsh = p.join(_rootfs.path, 'opt', 'dsh', 'bin', 'dsh');
    final dshType = await FileSystemEntity.type(dsh, followLinks: false);
    if (dshType == FileSystemEntityType.notFound) {
      throw const LocalRuntimeException(
        'npm_failed',
        'npm finished but /opt/dsh/bin/dsh does not exist',
      );
    }
    final version = await _guestValue(
      native,
      '/opt/dsh/bin/dsh --version',
      failureCode: 'npm_failed',
      timeout: const Duration(seconds: 180),
    );
    if (version == null) {
      throw const LocalRuntimeException(
        'npm_failed',
        'dsh --version did not answer',
      );
    }
    await _dietDshTree(
      native,
      onEvent,
      registries: registries,
      dshVersion: version,
    );
    return version;
  }

  Future<List<Uri?>> _npmRegistries() async {
    final registry = await _selectNpmRegistry();
    // The mirror is a speed choice, never a single point of failure: if the
    // install fails there, npm runs again against its default registry.
    return <Uri?>[registry, if (registry != null) null];
  }

  /// Prepares the local npm project that owns the DSH package tree.
  ///
  /// Older releases installed DSH with `npm install -g`, and npm keeps a
  /// global package's dependencies nested under it; reifying a project over
  /// that tree leaves it nested too (verified with npm 9). A local `npm
  /// install` is what makes the tree diet able to hoist, so a global tree is
  /// removed and rebuilt once. A project tree is kept: npm updates it in
  /// place, and rewriting the manifest without the previous diet's direct
  /// dependencies lets npm prune them before the next scan.
  ///
  /// The tree holds no user data — DSH's state is in `/root/.dsh` — so
  /// [forceRebuild] may also remove it when a failed diet has left it in an
  /// unknown state.
  Future<void> _prepareDshProject(
    void Function(LocalDeployEvent event) onEvent, {
    bool forceRebuild = false,
  }) async {
    final lib = Directory(p.join(_rootfs.path, 'opt', 'dsh', 'lib'));
    final manifest = File(p.join(lib.path, 'package.json'));
    final nodeModules = Directory(p.join(lib.path, 'node_modules'));
    try {
      final wasProject = await _isDshProjectManifest(manifest);
      if (forceRebuild || (!wasProject && await nodeModules.exists())) {
        if (await nodeModules.exists()) {
          _emitLog(
            onEvent,
            LocalStep.dsh,
            '[dsh tree] rebuilding the npm tree in project layout]',
          );
        }
        await _deleteIfExists(nodeModules);
        await _deleteIfExists(File(p.join(lib.path, 'package-lock.json')));
      }
      await lib.create(recursive: true);
      await manifest.writeAsString(
        jsonEncode(<String, Object>{
          'name': 'easy-dsh-local-dsh',
          'private': true,
          'version': '1.0.0',
        }),
        flush: true,
      );
    } on FileSystemException catch (error) {
      throw LocalRuntimeException(
        'npm_failed',
        'could not prepare /opt/dsh/lib: ${error.message}',
      );
    }
  }

  Future<bool> _isDshProjectManifest(File manifest) async {
    try {
      if (!await manifest.exists()) return false;
      final Object? decoded = jsonDecode(await manifest.readAsString());
      return decoded is Map<String, dynamic> &&
          decoded['name'] == 'easy-dsh-local-dsh';
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  /// Points `/opt/dsh/bin/dsh` at the entry npm just installed.
  ///
  /// The path is read from the package manifest rather than hardcoded, so a
  /// DSH release that moves its launcher still boots; `/opt/dsh/bin` stays in
  /// the guest `PATH` as it did for the global install.
  Future<void> _ensureDshEntry() async {
    final packageRoot = p.join(
      _rootfs.path,
      'opt',
      'dsh',
      'lib',
      'node_modules',
      '@deepseek-ai',
      'dsh',
    );
    String? binPath;
    try {
      final manifest = File(p.join(packageRoot, 'package.json'));
      if (await manifest.exists()) {
        binPath = dshBinPathFromManifest(
          jsonDecode(await manifest.readAsString()),
        );
      }
    } on FileSystemException {
      // Fall through to the entry path DSH has always shipped.
    } on FormatException {
      // Fall through to the entry path DSH has always shipped.
    }
    String? guestTarget;
    if (binPath != null) {
      guestTarget = '/opt/dsh/lib/node_modules/@deepseek-ai/dsh/$binPath';
    } else {
      // npm's own `.bin` link is the next most reliable answer when the
      // manifest is unreadable; DSH's long-standing entry path is the last.
      final npmBin = p.join(
        _rootfs.path,
        'opt',
        'dsh',
        'lib',
        'node_modules',
        '.bin',
        'dsh',
      );
      final npmBinType = await FileSystemEntity.type(
        npmBin,
        followLinks: false,
      );
      guestTarget = npmBinType == FileSystemEntityType.notFound
          ? '/opt/dsh/lib/node_modules/@deepseek-ai/dsh/lib/bin.js'
          : '/opt/dsh/lib/node_modules/.bin/dsh';
    }
    final hostEntry = p.join(_rootfs.path, 'opt', 'dsh', 'bin', 'dsh');
    await Directory(p.dirname(hostEntry)).create(recursive: true);
    final type = await FileSystemEntity.type(hostEntry, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(hostEntry).delete(recursive: true);
    } else if (type == FileSystemEntityType.link) {
      await Link(hostEntry).delete();
    } else if (type != FileSystemEntityType.notFound) {
      await File(hostEntry).delete();
    }
    await Link(hostEntry).create(guestTarget);
  }

  /// Runs one npm install into the project prefix, trying each registry.
  ///
  /// [bestEffort] is for the optional tree diet: it tries only the selected
  /// mirror (so a broken mirror cannot double the wait), logs the failure and
  /// returns null. A required install throws the `npm_failed` error the
  /// deployment has always reported.
  Future<_GuestResult?> _npmInstall(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent, {
    required List<Uri?> registries,
    required List<String> packages,
    required Duration timeout,
    LocalStep step = LocalStep.dsh,
    bool bestEffort = false,
    bool preferOffline = false,
  }) async {
    final problems = <String>[];
    final attempts = bestEffort ? registries.take(1) : registries;
    for (final candidate in attempts) {
      final command = StringBuffer(
        '/opt/node/bin/npm install --prefix /opt/dsh/lib --save-exact '
        '--omit=dev --no-audit --no-fund ${packages.join(' ')}',
      );
      if (preferOffline) command.write(' --prefer-offline');
      if (candidate != null) command.write(' --registry $candidate');
      try {
        final result = await _runGuest(
          native,
          command: command.toString(),
          failureCode: 'npm_failed',
          timeout: timeout,
          onLine: (line) => _emitLog(onEvent, step, line),
        );
        if (result.exitCode == 0) return result;
        problems.add(
          summarizeHostFailure(
            exitCode: result.exitCode,
            stderr: result.stderr,
            stdout: result.stdout,
          ),
        );
      } on LocalRuntimeException catch (error) {
        problems.add(error.detail ?? error.code);
      }
    }
    final detail = problems.isEmpty
        ? 'npm install failed'
        : problems.join('; ');
    if (bestEffort) {
      _emitLog(onEvent, step, '[dsh tree] extra npm pass skipped: $detail]');
      return null;
    }
    throw LocalRuntimeException('npm_failed', detail);
  }

  /// Shrinks the npm tree that `dsh web` boots from and logs its size.
  ///
  /// A project `npm install` already hoists what it can, but an exact-pinned
  /// dependency nested under several dependents stays nested when a different
  /// version wins the top level. Re-running the project install with those
  /// versions as direct dependencies lets npm keep one copy; DSH's loader
  /// then probes far fewer paths at boot, and PRoot charges a ptrace round
  /// trip for each. Source maps and type declarations are removed because
  /// nothing at runtime reads them.
  ///
  /// Best effort by design: a tree that cannot be slimmed is still a working
  /// deployment. The one non-negotiable case is an extra npm pass that left
  /// `dsh --version` broken; then the plain tree is reinstalled so a failed
  /// optimisation cannot take the deployment down with it.
  Future<void> _dietDshTree(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent, {
    required List<Uri?> registries,
    required String dshVersion,
  }) async {
    final nodeModules = Directory(
      p.join(_rootfs.path, 'opt', 'dsh', 'lib', 'node_modules'),
    );
    if (!await nodeModules.exists()) {
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] /opt/dsh/lib/node_modules is missing; left as is]',
      );
      return;
    }
    NpmTreeSnapshot before;
    try {
      before = await scanNpmTree(nodeModules);
    } on FileSystemException catch (error) {
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] could not be read: ${error.message}]',
      );
      return;
    }
    _emitLog(onEvent, LocalStep.dsh, '[dsh tree] ${describeNpmTree(before)}]');

    final safeVersion = isSafeNpmVersion(dshVersion);
    final candidates = safeVersion ? hoistCandidates(before) : const <String>[];
    if (!safeVersion) {
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] the reported dsh version cannot be pinned; left as is]',
      );
    } else if (candidates.isNotEmpty) {
      final listed = candidates.take(4).join(' ');
      final more = candidates.length > 4 ? ' …' : '';
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] hoisting ${candidates.length} duplicated packages: '
        '$listed$more]',
      );
      final hoisted = await _npmInstall(
        native,
        onEvent,
        registries: registries,
        packages: <String>['@deepseek-ai/dsh@$dshVersion', ...candidates],
        timeout: _treeDietTimeout,
        bestEffort: true,
        preferOffline: true,
      );
      // The second install rewrites the package bin links; point the guest
      // entry at the freshly written manifest before trusting the result.
      await _ensureDshEntry();
      // Even a failed pass can have been killed halfway through reifying the
      // tree, so always check the entry point before keeping the result.
      if (await _dshVersionAfterDiet(native) == null) {
        _emitLog(
          onEvent,
          LocalStep.dsh,
          '[dsh tree] ${hoisted == null ? 'the interrupted extra pass' : 'hoisting'} '
          'left dsh unusable; restoring the plain tree]',
        );
        await _restorePlainDshTree(
          native,
          onEvent,
          registries: registries,
          dshVersion: dshVersion,
        );
      }
    } else if (before.excessCopies > 0) {
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] duplicates are below the hoist threshold; left as is]',
      );
    }

    try {
      final pruned = await pruneDevMetadata(nodeModules);
      final summary = describeNpmPrune(pruned);
      if (summary != null) {
        _emitLog(onEvent, LocalStep.dsh, '[dsh tree] $summary]');
      }
    } on FileSystemException catch (error) {
      _emitLog(
        onEvent,
        LocalStep.dsh,
        '[dsh tree] could not prune development files: ${error.message}]',
      );
    }

    try {
      final after = await scanNpmTree(nodeModules);
      _emitLog(onEvent, LocalStep.dsh, '[dsh tree] ${describeNpmTree(after)}]');
    } on FileSystemException {
      // The before log already shows what was there; a second read is only
      // for the report and must not turn a working deployment into a failure.
    }
  }

  Future<String?> _dshVersionAfterDiet(AndroidNativeInfo native) => _guestValue(
    native,
    '/opt/dsh/bin/dsh --version',
    failureCode: 'npm_failed',
    timeout: const Duration(seconds: 180),
  );

  Future<void> _restorePlainDshTree(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent, {
    required List<Uri?> registries,
    required String dshVersion,
  }) async {
    await _prepareDshProject(onEvent, forceRebuild: true);
    await _npmInstall(
      native,
      onEvent,
      registries: registries,
      packages: <String>['@deepseek-ai/dsh@$dshVersion'],
      timeout: const Duration(minutes: 30),
      preferOffline: true,
    );
    await _ensureDshEntry();
    if (await _dshVersionAfterDiet(native) == null) {
      throw const LocalRuntimeException(
        'npm_failed',
        'dsh --version failed after restoring the npm tree',
      );
    }
  }

  Future<String?> _installedNodeVersion(AndroidNativeInfo native) async {
    final binary = File(p.join(_rootfs.path, 'opt', 'node', 'bin', 'node'));
    if (!await binary.exists()) return null;
    return _guestValue(
      native,
      '/opt/node/bin/node --version',
      failureCode: 'node_download_failed',
    );
  }

  /// npm's version from the package Node ships in the rootfs; a host file read
  /// instead of another guest launch.
  Future<String?> _installedNpmVersion() async {
    final manifest = File(
      p.join(
        _rootfs.path,
        'opt',
        'node',
        'lib',
        'node_modules',
        'npm',
        'package.json',
      ),
    );
    try {
      if (!await manifest.exists()) return null;
      final decoded = jsonDecode(await manifest.readAsString());
      return decoded is Map<String, dynamic>
          ? _stringField(decoded, 'version')
          : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> _hasOfficeInstalled() => hasDocTools(
    Directory(p.join(_rootfs.path, 'opt', 'dsh', 'lib', 'node_modules')),
  );

  Future<void> _provisionOffice(
    AndroidNativeInfo native,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    final registries = await _npmRegistries();
    await _npmInstall(
      native,
      onEvent,
      registries: registries,
      packages: const <String>[docToolsSpec],
      timeout: const Duration(minutes: 15),
      step: LocalStep.office,
    );
  }

  Future<String?> _installedDshVersion(AndroidNativeInfo native) async {
    final binary = p.join(_rootfs.path, 'opt', 'dsh', 'bin', 'dsh');
    final type = await FileSystemEntity.type(binary, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    return _guestValue(
      native,
      '/opt/dsh/bin/dsh --version',
      failureCode: 'npm_failed',
    );
  }

  Future<void> _linkGuestBinary(String guestPath, String guestTarget) async {
    final hostPath = p.join(_rootfs.path, guestPath.substring(1));
    await Directory(p.dirname(hostPath)).create(recursive: true);
    final type = await FileSystemEntity.type(hostPath, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      if (type == FileSystemEntityType.directory) {
        await Directory(hostPath).delete(recursive: true);
      } else if (type == FileSystemEntityType.link) {
        await Link(hostPath).delete();
      } else {
        await File(hostPath).delete();
      }
    }
    // An absolute target is correct: PRoot resolves it inside the guest, and
    // the host never follows this link.
    await Link(hostPath).create(guestTarget);
  }

  Future<Directory?> _onlyDirectory(Directory parent) async {
    Directory? found;
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is! Directory) return null;
      if (found != null) return null;
      found = entity;
    }
    return found;
  }

  // --------------------------------------------------------------- guest exec

  Future<_GuestResult> _runGuest(
    AndroidNativeInfo native, {
    required String command,
    required String failureCode,
    Duration timeout = const Duration(minutes: 15),
    Map<String, String> environment = const <String, String>{},
    String guestCwd = SandboxPaths.home,
    void Function(String line)? onLine,
  }) async {
    await _support.create(recursive: true);
    await _tmpDir.create(recursive: true);
    ProotCommand.stageTalloc(native.nativeLibraryDir!, _tmpDir.path);
    final launch = ProotCommand.build(
      nativeLibraryDir: native.nativeLibraryDir!,
      rootfsDir: _rootfs.path,
      tmpDir: _tmpDir.path,
      guestCwd: guestCwd,
      command: command,
      environment: environment,
    );
    final Process process;
    try {
      process = await Process.start(
        launch.argv.first,
        launch.argv.sublist(1),
        environment: launch.processEnvironment,
        workingDirectory: launch.workingDirectory,
      );
    } on ProcessException catch (error) {
      throw _prootProcessError(error);
    }
    final stdout = <String>[];
    final stderr = <String>[];
    final stdoutDone = _drainLines(process.stdout, stdout, onLine);
    final stderrDone = _drainLines(process.stderr, stderr, onLine);
    final int exitCode;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      try {
        process.kill(ProcessSignal.sigkill);
      } on ProcessException {
        // Already gone.
      }
      throw LocalRuntimeException(
        failureCode,
        'timed out after ${timeout.inMinutes} min',
      );
    }
    await Future.wait<void>(<Future<void>>[stdoutDone, stderrDone])
        .timeout(const Duration(seconds: 10), onTimeout: () => const <void>[]);
    return _GuestResult(exitCode: exitCode, stdout: stdout, stderr: stderr);
  }

  Future<void> _drainLines(
    Stream<List<int>> stream,
    List<String> lines,
    void Function(String line)? onLine,
  ) {
    final done = Completer<void>();
    stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            lines.add(line);
            onLine?.call(line);
          },
          onError: (Object _) {},
          onDone: done.complete,
        );
    return done.future;
  }

  Future<String?> _guestValue(
    AndroidNativeInfo native,
    String command, {
    required String failureCode,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final result = await _runGuest(
        native,
        command: command,
        failureCode: failureCode,
        timeout: timeout,
      );
      if (result.exitCode != 0) return null;
      return result.firstStdoutLine;
    } on LocalRuntimeException {
      return null;
    }
  }

  Future<void> _watchServerExit(
    Process process,
    void Function(String line) onLog,
    void Function(int exitCode)? onServerExit,
  ) async {
    final exitCode = await process.exitCode;
    if (!identical(_serverProcess, process)) return;
    _serverExitCode = exitCode;
    if (identical(_requestedStop, process)) {
      // The app asked for this exit. Clear the retained handle so a later
      // start cannot mistake it for a live server, but do not call the crash
      // callback that would turn a normal Stop into "Needs attention".
      _requestedStop = null;
      _serverProcess = null;
      onLog('[dsh web stopped]');
      return;
    }
    onLog('[dsh web exited with code $exitCode]');
    // Reaching this point means the server died on its own; the controller
    // must retire the server it believes is running.
    onServerExit?.call(exitCode);
  }

  void _pipeLines(Process process, void Function(String line) onLine) {
    void drain(Stream<List<int>> stream) {
      stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(onLine, onError: (Object _) {});
    }

    drain(process.stdout);
    drain(process.stderr);
  }

  // ------------------------------------------------------------------ helpers

  Future<bool> _rootfsReady() async => await _readMarker() != null;

  Future<Map<String, dynamic>?> _readMarker() async {
    try {
      if (!await _readyMarker.exists()) return null;
      final Object? decoded = jsonDecode(await _readyMarker.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } catch (_) {
      // A damaged marker means "not installed", which is recoverable by
      // reinstalling; never crash probe() over it.
      return null;
    }
  }

  String? _stringField(Map<String, dynamic>? map, String key) {
    final value = map?[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<String?> _installedDistroId() async {
    final marker = await _readMarker();
    final id = marker?['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  LocalRuntimeException _prootProcessError(ProcessException error) {
    if (error.errorCode == 13) {
      return LocalRuntimeException(
        'proot_exec_denied',
        '${error.message} (${error.executable})',
      );
    }
    return LocalRuntimeException(
      'proot_missing',
      '${error.message} (${error.executable})',
    );
  }

  LocalRuntimeException _asRuntimeError(Object error, String fallbackCode) {
    if (error is LocalRuntimeException) return error;
    if (error is DownloadChecksumException) {
      return LocalRuntimeException(fallbackCode, 'SHA-256 mismatch');
    }
    if (error is FileSystemException && _isDiskFull(error)) {
      return LocalRuntimeException('disk_full', error.message);
    }
    if (error is TextFetchException) {
      return LocalRuntimeException(fallbackCode, error.problem);
    }
    if (error is SocketException || error is HttpException) {
      return LocalRuntimeException(fallbackCode, '$error');
    }
    if (error is TimeoutException) {
      return LocalRuntimeException(fallbackCode, '$error');
    }
    return LocalRuntimeException(fallbackCode, '$error');
  }

  bool _isDiskFull(FileSystemException error) {
    final code = error.osError?.errorCode;
    // ENOSPC is 28 on Linux and 112 on Android/iOS Darwin-style errors.
    if (code == 28 || code == 112) return true;
    final message = error.message.toLowerCase();
    return message.contains('no space left') ||
        message.contains('enospc') ||
        message.contains('no space');
  }

  String _fallbackCode(LocalStep step) => switch (step) {
    LocalStep.runtime => 'proot_missing',
    LocalStep.rootfs => 'rootfs_extract_failed',
    LocalStep.base => 'apt_failed',
    LocalStep.node => 'node_download_failed',
    LocalStep.dsh => 'npm_failed',
    LocalStep.office => 'npm_failed',
    LocalStep.check => 'npm_failed',
  };

  String _megabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _deleteIfExists(FileSystemEntity entity) async {
    if (await entity.exists()) {
      await entity.delete(recursive: true);
    }
  }

  void _emitStep(
    void Function(LocalDeployEvent event) onEvent,
    LocalStep step,
    LocalStepState state, {
    double? fraction,
    String? detail,
  }) {
    onEvent(
      LocalDeployEvent(
        step: step,
        state: state,
        fraction: fraction,
        detail: detail,
      ),
    );
  }

  void _emitLog(
    void Function(LocalDeployEvent event) onEvent,
    LocalStep step,
    String line,
  ) {
    final clipped = clippedLogLine(line);
    if (clipped.trim().isEmpty) return;
    onEvent(LocalDeployEvent.log(step, clipped));
  }
}

/// One discovered Ubuntu base image: the core release record plus the digest
/// joined from the release's `SHA256SUMS`.
final class _UbuntuTarget {
  const _UbuntuTarget({
    required this.release,
    required this.fileName,
    required this.sha256,
  });

  final UbuntuRelease release;
  final String fileName;
  final String sha256;

  String get id => 'ubuntu-${release.version}';

  String get label => 'Ubuntu ${release.version}';

  String get detail {
    final bytes = release.bytes;
    return bytes == null
        ? release.arch
        : '${release.arch} · ${approximateSize(bytes)}';
  }
}

/// One finished guest command: its exit code and captured output lines.
final class _GuestResult {
  /// Creates the result.
  const _GuestResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// The guest command's exit code.
  final int exitCode;

  /// Standard output lines, in order.
  final List<String> stdout;

  /// Standard error lines, in order.
  final List<String> stderr;

  /// The first non-empty stdout line, e.g. a version printed by `--version`.
  String? get firstStdoutLine {
    for (final line in stdout) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }
}
