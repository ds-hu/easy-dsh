// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart' as core;
import 'package:path/path.dart' as p;

import 'directory_files.dart';
import 'doc_tools.dart';
import 'download.dart';
import 'host_layout.dart';
import 'host_process.dart';
import 'network.dart';
import 'runtime.dart';

/// The desktop local deployment: `dsh web` as a normal process on the host.
///
/// Linux, macOS and Windows have a process table and Node.js publishes a
/// portable build for each, so this runtime needs no virtualisation layer: it
/// runs the host's own `dsh`, or downloads a portable Node into the app's
/// private storage when the system's Node is missing or older than DSH's
/// engine requirement.
///
/// Everything lives under one support directory (the app support directory
/// plus `local-dsh`, see [HostLayout]):
///
/// ```
/// node/VERSION/      portable Node, only when the system one is unusable
/// npm-global/        the `npm install -g` prefix that owns `dsh`
/// dsh-home/          DSH_HOME
/// downloads/         transient Node archives
/// logs/dsh-web.log   server output, appended so the log survives a restart
/// home/              HOME for the child, and the `dsh web` working directory
/// ```
///
/// `dsh web` runs with the child's HOME as its working directory and the file
/// manager is rooted there: there is no second directory to manage, and
/// removing the deployment removes all state the app created.
///
/// The runtime never prints the launch token: the `dsh web:` URL line is
/// parsed for [LocalServer.launchToken] and redacted before it reaches the
/// log file or `onLog`.
final class HostRuntime implements LocalEnvironmentRuntime {
  /// Creates the runtime under [supportDirectory], the `local-dsh` directory
  /// inside the app's support directory.
  ///
  /// Every optional parameter exists for tests: [platform] overrides
  /// [Platform.operatingSystem], [arch] the detected host architecture,
  /// [environment] the parent environment, [fetchText] the metadata fetcher,
  /// [runner] the child-process runner, and [clock] the timestamp source.
  /// Production passes none of them.
  HostRuntime({
    required Directory supportDirectory,
    String? platform,
    String? arch,
    Map<String, String>? environment,
    Future<String> Function(Uri url)? fetchText,
    HostProcessRunner? runner,
    DateTime Function()? clock,
  }) : _platform = platform ?? Platform.operatingSystem,
       _archOverride = arch,
       _environment = Map<String, String>.unmodifiable(
         environment ?? Platform.environment,
       ),
       _fetchText = fetchText ?? fetchTextFromNetwork,
       _runner = runner ?? runHostProcess,
       _clock = clock ?? DateTime.now,
       _layout = HostLayout(
         supportDirectory: supportDirectory,
         windows: (platform ?? Platform.operatingSystem) == 'windows',
       );

  /// The Node.js version DSH needs; the portable fallback is only taken when
  /// the system Node is older.
  static const String _minimumNodeVersion = '24.9.0';

  /// Where nodejs.org lists every release.
  static const String _nodeIndexUrl = 'https://nodejs.org/dist/index.json';

  /// How long `dsh web` may take to answer before the start is failed.
  static const int _startTimeoutSeconds = 45;

  /// Per-command timeout for the short metadata probes.
  static const Duration _probeTimeout = Duration(seconds: 3);

  /// `npm install -g` can be slow on a cold cache; the user sees its log.
  static const Duration _installTimeout = Duration(minutes: 30);

  final String _platform;
  final String? _archOverride;
  final Map<String, String> _environment;
  final Future<String> Function(Uri url) _fetchText;
  final HostProcessRunner _runner;
  final DateTime Function() _clock;
  final HostLayout _layout;

  Process? _serverProcess;
  int? _serverExitCode;
  IOSink? _logSink;
  DirectoryFileSystem? _fileSystem;
  bool _legacyWorkspaceMoved = false;
  List<LocalDistroOption>? _distroOptions;
  _NodeFacts? _facts;
  Future<String?>? _archFuture;
  Future<String?>? _nodeTargetFuture;

  /// The deployment's on-disk layout, for the management screen's paths and
  /// for tests.
  HostLayout get layout => _layout;

  bool get _windows => _platform == 'windows';

  bool get _supported => isDesktopOperatingSystem(_platform);

  @override
  LocalRuntimeKind get kind => LocalRuntimeKind.host;

  @override
  String get platformLabel => hostPlatformLabel(_platform);

  @override
  String get defaultDistroId => 'host';

  @override
  Future<List<LocalDistroOption>> distros() async {
    final cached = _distroOptions;
    if (cached != null) return cached;
    final facts = await _readFacts();
    final node = facts.node;
    final detail = node == null
        ? 'Node LTS (portable)'
        : 'Node ${node.version} (${node.portable ? 'portable' : 'system'})';
    final options = List<LocalDistroOption>.unmodifiable(<LocalDistroOption>[
      LocalDistroOption(id: 'host', label: platformLabel, detail: detail),
    ]);
    _distroOptions = options;
    return options;
  }

  @override
  Future<LocalProbe> probe() async {
    final arch = await _hostArch();
    if (!_supported) {
      return LocalProbe(
        supported: false,
        unsupportedReason: 'unsupported_platform',
        arch: arch,
      );
    }
    // Best effort and cached: the versions are the runtime facts the
    // management screen shows, and nothing here may throw.
    _NodeFacts facts;
    try {
      facts = await _readFacts();
    } on Object {
      // An unreadable deployment directory is reported as "not installed"
      // rather than failing the probe; refresh can retry.
      facts = (node: null, systemNode: null);
    }
    final rootfsReady = await _dshLauncherExists();
    final systemNode = facts.systemNode;
    final String? nodeVersion;
    final String? nodeTarget;
    if (systemNode != null && core.nodeVersionIsUsable(systemNode.version)) {
      nodeVersion = systemNode.version;
      nodeTarget = null;
    } else if (rootfsReady) {
      // Already installed: there is no download to preview, and a local
      // connection must not wait on the network.
      nodeVersion = null;
      nodeTarget = null;
    } else {
      // The setup screen says which Node will be downloaded instead.
      nodeVersion = null;
      nodeTarget = await _nodeTargetVersion();
    }
    return LocalProbe(
      supported: true,
      rootfsReady: rootfsReady,
      distroLabel: platformLabel,
      arch: arch,
      diskBytes: await _diskFreeBytes(),
      // The UI and DSH speak POSIX guest paths; on the desktop they map to
      // the `<support>/home` directory.
      sandboxPath: core.SandboxPaths.home,
      nodeVersion: nodeVersion,
      nodeTarget: nodeTarget,
    );
  }

  @override
  Future<void> install({
    required String distroId,
    bool withOffice = false,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    if (!_supported) {
      throw LocalRuntimeException(
        'unsupported_platform',
        'the desktop runtime needs Linux, macOS or Windows',
      );
    }
    // The host is the only distribution; [distroId] is the stored `host` id
    // and needs no lookup.
    var step = LocalStep.node;
    try {
      await _layout.support.create(recursive: true);
      _emit(
        onEvent,
        LocalStep.node,
        LocalStepState.running,
        detail: 'node --version',
      );
      final systemNode = await _systemNode();
      // A system Node without npm (a split distro package) is as unusable as
      // an old one: the portable build ships both.
      final systemUsable =
          systemNode != null &&
          core.nodeVersionIsUsable(systemNode.version) &&
          await _npmAnswers(systemNode);
      final _NodeRuntime node;
      if (systemNode != null && systemUsable) {
        node = systemNode;
        _emit(
          onEvent,
          LocalStep.node,
          LocalStepState.done,
          detail: 'node ${systemNode.version} (system)',
        );
      } else {
        if (systemNode != null) {
          final reason = core.nodeVersionIsUsable(systemNode.version)
              ? 'has no usable npm'
              : 'is older than $_minimumNodeVersion';
          _emit(
            onEvent,
            LocalStep.node,
            LocalStepState.running,
            detail: 'node ${systemNode.version} $reason',
          );
        }
        node = await _provisionPortableNode(onEvent);
        _emit(
          onEvent,
          LocalStep.node,
          LocalStepState.done,
          detail: 'node ${node.version} (portable)',
        );
      }

      step = LocalStep.dsh;
      await _installDsh(node, onEvent);

      step = LocalStep.office;
      if (withOffice) {
        await _installOfficePackage(node, onEvent);
      } else {
        _emit(
          onEvent,
          LocalStep.office,
          LocalStepState.skipped,
          detail: 'not selected',
        );
      }

      step = LocalStep.check;
      _emit(onEvent, LocalStep.check, LocalStepState.running);
      final version = await _dshVersion(node);
      if (version == null) {
        throw const LocalRuntimeException(
          'dsh_version_failed',
          'dsh --version did not answer',
        );
      }
      _emit(
        onEvent,
        LocalStep.check,
        LocalStepState.done,
        detail: 'dsh $version',
      );
      _invalidateFacts();
    } on Object catch (error) {
      final mapped = _asRuntimeError(step, error);
      _emit(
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
    if (!_supported) {
      throw LocalRuntimeException(
        'unsupported_platform',
        'the desktop runtime needs Linux, macOS or Windows',
      );
    }
    try {
      final node = await _locateNode();
      if (node == null) {
        throw const LocalRuntimeException(
          'dsh_install_failed',
          'no Node.js runtime is installed',
        );
      }
      await _installOfficePackage(node, onEvent);
      _invalidateFacts();
    } on Object catch (error) {
      final mapped = _asRuntimeError(LocalStep.office, error);
      _emit(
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
    if (!_supported) {
      throw LocalRuntimeException(
        'unsupported_platform',
        'the desktop runtime needs Linux, macOS or Windows',
      );
    }
    var step = LocalStep.dsh;
    try {
      _emit(
        onEvent,
        LocalStep.node,
        LocalStepState.skipped,
        detail: 'Node.js is already installed',
      );
      await _layout.support.create(recursive: true);
      final node = await _locateNode();
      if (node == null) {
        throw const LocalRuntimeException(
          'dsh_install_failed',
          'no Node.js runtime is installed',
        );
      }
      await _installDsh(node, onEvent);

      // An update replaces DSH only: the document tools the user chose are
      // left exactly as they are.
      _emit(
        onEvent,
        LocalStep.office,
        LocalStepState.skipped,
        detail: 'left as installed',
      );

      step = LocalStep.check;
      _emit(onEvent, LocalStep.check, LocalStepState.running);
      final version = await _dshVersion(node);
      if (version == null) {
        throw const LocalRuntimeException(
          'dsh_version_failed',
          'dsh --version did not answer',
        );
      }
      _emit(
        onEvent,
        LocalStep.check,
        LocalStepState.done,
        detail: 'dsh $version',
      );
      _invalidateFacts();
    } on Object catch (error) {
      final mapped = _asRuntimeError(step, error);
      _emit(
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
    await _migrateLegacyWorkspace();
    try {
      return await _startServer(
        port: port,
        environment: environment,
        onLog: onLog,
        onStage: onStage,
        onServerExit: onServerExit,
      );
    } on LocalRuntimeException {
      rethrow;
    } on Object catch (error) {
      // A failed start must not leave a child process or an open log behind.
      await stop();
      throw LocalRuntimeException('dsh_start_failed', _brief(error));
    }
  }

  Future<LocalServer> _startServer({
    required int port,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    void Function(LocalStartStage stage)? onStage,
    void Function(int exitCode)? onServerExit,
  }) async {
    if (!_supported) {
      throw const LocalRuntimeException(
        'dsh_start_failed',
        'the desktop runtime is not supported on this platform',
      );
    }
    // A second start must not leave a second dsh web holding the port.
    await stop();
    final boundPort = await localStartPort(port);
    final node = await _locateNode();
    final command = await _dshCommand(node, dshWebArguments(port: boundPort));
    if (command == null) {
      throw const LocalRuntimeException(
        'dsh_start_failed',
        'the DSH launcher is not installed',
      );
    }
    await _layout.home.create(recursive: true);
    await _layout.dshHome.create(recursive: true);
    await _layout.logs.create(recursive: true);
    final childEnvironment = buildChildEnvironment(
      base: _environment,
      pathPrefixes: _pathPrefixes(node),
      home: _layout.home.path,
      dshHome: _layout.dshHome.path,
      extra: environment,
      windows: _windows,
    );
    final sink = File(_layout.webLog.path).openWrite(mode: FileMode.append);
    sink.writeln(
      '--- dsh web starting ${_clock().toUtc().toIso8601String()} ---',
    );
    _logSink = sink;
    final Process process;
    try {
      process = await _startProcess(
        command,
        environment: childEnvironment,
        workingDirectory: _layout.home.path,
        failureCode: 'dsh_start_failed',
      );
    } on Object {
      await stop();
      rethrow;
    }
    _serverProcess = process;
    _serverExitCode = null;
    // The child exists from here on; the remaining start time is `dsh web`
    // booting and printing its URL. Report it after the handle is stored so a
    // fast exit is still observed against the active process.
    onStage?.call(LocalStartStage.booting);

    DshWebAnnouncement? announced;
    final tail = <String>[];
    void handleLine(String rawLine) {
      final redacted = redactDshWebLaunchToken(rawLine);
      // The sink is cleared by stop() before it is closed, so a line that
      // arrives while shutting down is dropped rather than written to a
      // closed sink.
      _logSink?.writeln(redacted);
      onLog(redacted);
      announced ??= parseDshWebAnnouncement(rawLine);
      tail.add(clippedLogLine(redacted));
      if (tail.length > 8) tail.removeAt(0);
    }

    _pipeLines(process.stdout, handleLine);
    _pipeLines(process.stderr, handleLine);
    unawaited(_watchServerExit(process, handleLine, onServerExit));

    // The printed URL is the readiness signal: `dsh web` prints it once it is
    // listening, so there is no health request to wait for.
    final stopwatch = Stopwatch()..start();
    var problem = 'dsh web did not print its URL';
    while (announced == null) {
      final exitCode = _serverExitCode;
      if (exitCode != null) {
        problem = 'dsh web exited with code $exitCode before printing its URL';
        break;
      }
      if (stopwatch.elapsed > const Duration(seconds: _startTimeoutSeconds)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final serverAnnouncement = announced;
    if (serverAnnouncement == null) {
      final lastOutput = clippedLogLine(tail.join(' | '));
      await stop();
      throw LocalRuntimeException(
        'dsh_start_failed',
        <String>[problem, if (lastOutput.isNotEmpty) lastOutput].join(': '),
      );
    }
    return LocalServer(
      port: serverAnnouncement.port,
      uri: serverAnnouncement.uri,
      launchToken: serverAnnouncement.token,
      pid: process.pid,
    );
  }

  @override
  Future<void> stop() async {
    final process = _serverProcess;
    final sink = _logSink;
    _serverProcess = null;
    _serverExitCode = null;
    _logSink = null;
    if (process != null) await _terminate(process);
    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } on Object {
        // The OS may already have closed the file; stopping is idempotent.
      }
    }
  }

  @override
  Future<void> stopAdoptedServer(int pid) async {
    if (pid <= 0) return;
    try {
      Process.killPid(pid);
    } on Object {
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    try {
      Process.killPid(pid, ProcessSignal.sigkill);
    } on Object {
      // It exited between the signals.
    }
  }

  /// Moves files from the 0.3.2 `workspace/` directory into the sandbox home.
  ///
  /// Versions before 0.3.3 made `workspace/` the `dsh web` working directory;
  /// moving its entries here keeps them visible in the sandbox file manager.
  /// Existing names win, and failures leave the legacy files in place.
  Future<void> _migrateLegacyWorkspace() async {
    if (_legacyWorkspaceMoved) return;
    _legacyWorkspaceMoved = true;
    final legacy = Directory(p.join(_layout.support.path, 'workspace'));
    if (!await legacy.exists()) return;
    await _layout.home.create(recursive: true);
    await for (final entity in legacy.list()) {
      final target = p.join(_layout.home.path, p.basename(entity.path));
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

  @override
  Future<LocalVersions> versions() async {
    final arch = await _hostArch();
    if (!_supported) {
      return LocalVersions(rootfs: platformLabel, arch: arch);
    }
    final node = await _locateNode();
    return LocalVersions(
      node: node == null
          ? null
          : await _runVersionCommand(
              HostCommand(node.nodeExecutable, versionArguments()),
              node: node,
              timeout: const Duration(seconds: 5),
            ),
      npm: node == null
          ? null
          : await _runVersionCommand(
              node.npm(versionArguments()),
              node: node,
              timeout: const Duration(seconds: 5),
            ),
      dsh: await _dshVersion(node),
      rootfs: platformLabel,
      arch: arch,
      officeInstalled: await _officeInstalled(),
    );
  }

  /// Whether the document preview engine sits in the app's npm prefix.
  ///
  /// A global prefix nests packages under `lib/node_modules` on POSIX and
  /// directly under `node_modules` on Windows.
  Future<bool> _officeInstalled() => hasDocTools(
    Directory(
      p.join(
        _layout.npmGlobal.path,
        _windows ? 'node_modules' : p.join('lib', 'node_modules'),
      ),
    ),
  );

  @override
  Future<LocalFileSystem> files() async {
    final cached = _fileSystem;
    if (cached != null) return cached;
    await _migrateLegacyWorkspace();
    await _layout.home.create(recursive: true);
    final fileSystem = DirectoryFileSystem(
      root: _layout.home,
      guestRoot: core.SandboxPaths.home,
    );
    _fileSystem = fileSystem;
    return fileSystem;
  }

  @override
  Future<void> remove() async {
    await stop();
    FileSystemException? failure;
    for (final directory in <Directory>[
      _layout.nodeRoot,
      _layout.npmGlobal,
      _layout.dshHome,
      _layout.home,
      _layout.logs,
      _layout.downloads,
    ]) {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        failure ??= error;
      }
    }
    _fileSystem = null;
    _invalidateFacts();
    if (failure != null) {
      throw LocalRuntimeException(
        'remove_failed',
        failure.osError?.message ??
            'a deployment directory could not be deleted',
      );
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
  }

  // ---------------------------------------------------------------- Node.js

  /// The Node.js installation this runtime will run commands with: a portable
  /// copy when one exists (it was installed because the system's was too old),
  /// otherwise the system's own.
  Future<_NodeRuntime?> _locateNode() async {
    final portable = await _installedPortableNode();
    if (portable != null) return portable;
    return _systemNode();
  }

  /// The system `node --version`, best effort: null when Node is missing,
  /// broken or slower than [_probeTimeout].
  Future<_NodeRuntime?> _systemNode() async {
    final command = systemNodeCommand(windows: _windows);
    final result = await _run(command, environment: _environment);
    if (result == null || result.exitCode != 0) return null;
    final version = firstVersionLine(processStdout(result));
    if (version == null) return null;
    return _NodeRuntime(
      nodeExecutable: command.executable,
      npmExecutable: systemNpmExecutable(windows: _windows),
      version: version,
      portable: false,
    );
  }

  /// The newest installed portable Node that still runs, if any.
  Future<_NodeRuntime?> _installedPortableNode() async {
    for (final version in await _installedPortableVersions()) {
      final installed = await _installedNodeAt(version);
      if (installed != null) return installed;
    }
    return null;
  }

  /// The portable Node installed at `node/VERSION/`, when it works.
  Future<_NodeRuntime?> _installedNodeAt(String version) async {
    final executable = _layout.portableNode(version);
    if (!await executable.exists()) return null;
    final output = await _runVersionCommand(
      HostCommand(executable.path, versionArguments()),
      timeout: const Duration(seconds: 5),
    );
    if (output == null) return null;
    return _portableRuntime(version, output);
  }

  /// The [_NodeRuntime] for the portable Node at `node/VERSION/`.
  ///
  /// Windows gets npm without its batch shim: `node.exe npm-cli.js` has no
  /// cmd.exe quoting rules to negotiate, so paths with spaces stay intact.
  _NodeRuntime _portableRuntime(String version, String reportedVersion) {
    final nodeExecutable = _layout.portableNode(version).path;
    return _NodeRuntime(
      nodeExecutable: nodeExecutable,
      npmExecutable: _windows
          ? nodeExecutable
          : _layout.portableNpm(version).path,
      npmArgumentsPrefix: _windows
          ? <String>[_layout.portableNpmCli(version).path]
          : const <String>[],
      version: reportedVersion,
      portable: true,
      executableDirectory: _layout.portableNodeBin(version).path,
    );
  }

  /// The version directories under `node/`, newest first; unparseable names
  /// sort last rather than being dropped.
  Future<List<String>> _installedPortableVersions() async {
    final root = _layout.nodeRoot;
    if (!await root.exists()) return const <String>[];
    final versions = <String>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory) versions.add(p.basename(entity.path));
    }
    versions.sort((left, right) {
      final a = core.SemanticVersion.tryParse(left);
      final b = core.SemanticVersion.tryParse(right);
      if (a == null && b == null) return right.compareTo(left);
      if (a == null) return 1;
      if (b == null) return -1;
      return b.compareTo(a);
    });
    return versions;
  }

  /// Downloads and unpacks the newest Node LTS for this host into
  /// `node/VERSION/`, reusing an installed copy when the release is already
  /// there.
  ///
  /// The caller emits the step's final done event; this method emits the
  /// running transitions (`downloading`, `verifying checksum`, `unpacking`)
  /// and download fractions.
  Future<_NodeRuntime> _provisionPortableNode(
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    final nodePlatform = hostNodePlatform(_platform);
    final arch = await _hostArch();
    if (nodePlatform == null || arch == null) {
      throw LocalRuntimeException(
        'node_download_failed',
        'no Node.js build for $_platform-${arch ?? 'unknown'}',
      );
    }
    _emit(
      onEvent,
      LocalStep.node,
      LocalStepState.running,
      detail: 'resolving Node.js LTS',
    );
    final String indexJson;
    try {
      indexJson = await _fetchText(Uri.parse(_nodeIndexUrl));
    } on Object catch (error) {
      throw LocalRuntimeException('node_download_failed', _brief(error));
    }
    final release = core.pickLatestLtsNode(
      indexJson,
      platform: nodePlatform,
      arch: arch,
    );
    if (release == null) {
      throw LocalRuntimeException(
        'node_download_failed',
        'no Node.js LTS for $nodePlatform-$arch',
      );
    }
    if (!core.nodeVersionIsUsable(release.version)) {
      // e.g. linux-armv7l: the newest LTS with a build there predates the
      // engine DSH requires, and installing it would only fail later.
      throw LocalRuntimeException(
        'node_download_failed',
        'Node.js LTS for $nodePlatform-$arch is ${release.version}, '
            'older than $_minimumNodeVersion',
      );
    }
    final version = release.version;
    final installed = await _installedNodeAt(version);
    if (installed != null) return installed;

    final fileName = release.download.pathSegments.last;
    _emit(
      onEvent,
      LocalStep.node,
      LocalStepState.running,
      detail: 'downloading Node $version',
    );
    final String checksums;
    try {
      checksums = await _fetchText(release.checksums);
    } on Object catch (error) {
      throw LocalRuntimeException('node_download_failed', _brief(error));
    }
    final digest = core.parseSha256Sums(checksums)[fileName];
    if (digest == null) {
      throw LocalRuntimeException(
        'node_checksum_failed',
        'SHASUMS256.txt has no entry for $fileName',
      );
    }

    final archive = File(p.join(_layout.downloads.path, fileName));
    await _layout.downloads.create(recursive: true);
    var verified = false;
    if (await archive.exists()) {
      verified = await verifySha256(archive, digest);
      if (!verified) await _deleteQuietly(archive);
    }
    if (!verified) {
      var lastEmit = 0;
      try {
        await downloadToFile(
          release.download,
          archive,
          onProgress: (received, total) {
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastEmit < 250) return;
            lastEmit = now;
            _emit(
              onEvent,
              LocalStep.node,
              LocalStepState.running,
              fraction: total == null || total <= 0
                  ? null
                  : (received / total).clamp(0.0, 1.0),
            );
          },
        );
      } on Object catch (error) {
        throw LocalRuntimeException('node_download_failed', _brief(error));
      }
    }

    _emit(
      onEvent,
      LocalStep.node,
      LocalStepState.running,
      detail: 'verifying checksum',
    );
    if (!verified) {
      verified = await verifySha256(archive, digest);
      if (!verified) {
        await _deleteQuietly(archive);
        throw LocalRuntimeException(
          'node_checksum_failed',
          'SHA-256 mismatch for $fileName: expected $digest',
        );
      }
    }
    _emit(onEvent, LocalStep.node, LocalStepState.running, detail: 'unpacking');
    final staging = Directory(
      p.join(_layout.downloads.path, 'node-extract-${randomId()}'),
    );
    try {
      await staging.create(recursive: true);
      if (release.zip) {
        await extractZip(archive, staging);
      } else {
        await extractTarGz(archive, staging);
      }
      final top = await _onlyDirectory(staging);
      if (top == null) {
        throw const FormatException(
          'the Node.js archive is not a single top-level directory',
        );
      }
      final target = _layout.portableNodeDirectory(version);
      await _deleteQuietly(target);
      await target.parent.create(recursive: true);
      await top.rename(target.path);
    } on Object catch (error) {
      throw LocalRuntimeException('node_extract_failed', _brief(error));
    } finally {
      await _deleteQuietly(staging);
    }
    // The archive was only needed for this extraction; a retry downloads it
    // again rather than keeping tens of megabytes around.
    await _deleteQuietly(archive);

    final installedVersion = await _runVersionCommand(
      HostCommand(_layout.portableNode(version).path, versionArguments()),
      timeout: const Duration(seconds: 10),
    );
    if (installedVersion == null) {
      throw const LocalRuntimeException(
        'node_extract_failed',
        'the unpacked Node.js did not run',
      );
    }
    return _portableRuntime(version, installedVersion);
  }

  // ------------------------------------------------------------------- DSH

  /// `npm install -g @deepseek-ai/dsh@latest` into the app's npm prefix, with
  /// the output streamed to the deployment log.
  Future<void> _installDsh(
    _NodeRuntime node,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    await _layout.support.create(recursive: true);
    await _layout.npmGlobal.create(recursive: true);
    await _layout.home.create(recursive: true);
    await _layout.dshHome.create(recursive: true);
    final prefix = _layout.npmGlobal.path;
    // Windows runs npm.cmd through cmd.exe. cmd.exe drops the quotes around a
    // quoted executable path when more quoted arguments follow, so an absolute
    // `--prefix` (app support paths may contain spaces) would break the
    // launcher path. A relative prefix, resolved from the working directory
    // below, keeps every argument space-free.
    final prefixArgument = _windows ? p.windows.basename(prefix) : prefix;
    final command = npmInstallCommand(
      npm: node.npmExecutable,
      prefix: prefixArgument,
    );
    _emit(
      onEvent,
      LocalStep.dsh,
      LocalStepState.running,
      detail: 'npm install -g @deepseek-ai/dsh@latest',
    );
    final childEnvironment = buildChildEnvironment(
      base: _environment,
      pathPrefixes: _pathPrefixes(node),
      home: _layout.home.path,
      dshHome: _layout.dshHome.path,
      extra: <String, String>{'npm_config_prefix': prefix},
      windows: _windows,
    );
    final result = await _runStreaming(
      command,
      environment: childEnvironment,
      workingDirectory: _layout.support.path,
      timeout: _installTimeout,
      failureCode: 'dsh_install_failed',
      onLine: (line) => _emitLog(onEvent, LocalStep.dsh, line),
    );
    if (result.exitCode != 0) {
      throw LocalRuntimeException(
        'dsh_install_failed',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stderr: result.stderr,
          stdout: result.stdout,
        ),
      );
    }
    final version = await _dshVersion(node);
    _emit(
      onEvent,
      LocalStep.dsh,
      LocalStepState.done,
      detail: version == null
          ? '@deepseek-ai/dsh@latest'
          : '@deepseek-ai/dsh $version',
    );
  }

  /// `npm install -g @deepseek-ai/libreoffice-kit-wasm` into the app's npm
  /// prefix, with the output streamed to the deployment log.
  Future<void> _installOfficePackage(
    _NodeRuntime node,
    void Function(LocalDeployEvent event) onEvent,
  ) async {
    await _layout.support.create(recursive: true);
    await _layout.npmGlobal.create(recursive: true);
    final prefix = _layout.npmGlobal.path;
    final prefixArgument = _windows ? p.windows.basename(prefix) : prefix;
    final command = npmInstallCommand(
      npm: node.npmExecutable,
      prefix: prefixArgument,
      package: docToolsSpec,
    );
    _emit(
      onEvent,
      LocalStep.office,
      LocalStepState.running,
      detail: 'npm install -g $docToolsSpec',
    );
    final childEnvironment = buildChildEnvironment(
      base: _environment,
      pathPrefixes: _pathPrefixes(node),
      home: _layout.home.path,
      dshHome: _layout.dshHome.path,
      extra: <String, String>{'npm_config_prefix': prefix},
      windows: _windows,
    );
    final result = await _runStreaming(
      command,
      environment: childEnvironment,
      workingDirectory: _layout.support.path,
      timeout: _installTimeout,
      failureCode: 'dsh_install_failed',
      onLine: (line) => _emitLog(onEvent, LocalStep.office, line),
    );
    if (result.exitCode != 0) {
      throw LocalRuntimeException(
        'dsh_install_failed',
        summarizeHostFailure(
          exitCode: result.exitCode,
          stderr: result.stderr,
          stdout: result.stdout,
        ),
      );
    }
    _emit(
      onEvent,
      LocalStep.office,
      LocalStepState.done,
      detail: docToolsPackage,
    );
  }

  /// Whether npm itself runs for [node]: a split distro package can install
  /// Node without npm, and the portable build is then the better choice.
  Future<bool> _npmAnswers(_NodeRuntime node) async =>
      await _runVersionCommand(node.npm(versionArguments()), node: node) !=
      null;

  /// The installed DSH version, or null when no command answers.
  Future<String?> _dshVersion(_NodeRuntime? node) async {
    final command = await _dshCommand(node, versionArguments());
    if (command == null) return null;
    return _runVersionCommand(
      command,
      node: node,
      timeout: const Duration(seconds: 10),
    );
  }

  /// The command that runs the installed DSH CLI: the launcher npm created,
  /// or the package entry point through [node] when npm made no launcher.
  ///
  /// Windows prefers the package entry even when the launcher exists: a
  /// `.cmd` shim has to go through cmd.exe, whose quoting rules mangle
  /// absolute paths containing spaces, while `node` and the entry point take
  /// them verbatim.
  Future<HostCommand?> _dshCommand(
    _NodeRuntime? node,
    List<String> arguments,
  ) async {
    if (_windows && node != null) {
      final command = await _moduleEntryCommand(node, arguments);
      if (command != null) return command;
    }
    for (final launcher in _layout.dshLauncherCandidates) {
      if (await launcher.exists()) return HostCommand(launcher.path, arguments);
    }
    if (node == null) return null;
    return _moduleEntryCommand(node, arguments);
  }

  Future<HostCommand?> _moduleEntryCommand(
    _NodeRuntime node,
    List<String> arguments,
  ) async {
    for (final entry in _layout.dshModuleEntryCandidates) {
      if (await entry.exists()) {
        return HostCommand(node.nodeExecutable, <String>[
          entry.path,
          ...arguments,
        ]);
      }
    }
    return null;
  }

  Future<bool> _dshLauncherExists() async {
    for (final launcher in _layout.dshLauncherCandidates) {
      if (await launcher.exists()) return true;
    }
    return false;
  }

  // ------------------------------------------------------------- processes

  /// Runs [command] to completion with a timeout, returning null on any
  /// failure: version probes and `df` are informational and never throw.
  Future<ProcessResult?> _run(
    HostCommand command, {
    required Map<String, String> environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      return await _runner(
        command.processExecutable(windows: _windows),
        command.processArguments(windows: _windows),
        environment: environment,
        workingDirectory: workingDirectory,
      ).timeout(timeout);
    } on TimeoutException {
      return null;
    } on ProcessException {
      return null;
    } on Object {
      return null;
    }
  }

  /// Starts a command with piped output.
  Future<Process> _startProcess(
    HostCommand command, {
    required Map<String, String> environment,
    required String workingDirectory,
    required String failureCode,
  }) async {
    try {
      return await Process.start(
        command.processExecutable(windows: _windows),
        command.processArguments(windows: _windows),
        environment: environment,
        workingDirectory: workingDirectory,
      );
    } on ProcessException catch (error) {
      // Only the executable's name: the full path contains the user's home.
      final name = p.basename(command.processExecutable(windows: _windows));
      throw LocalRuntimeException(
        failureCode,
        'cannot run $name: ${error.message}',
      );
    }
  }

  /// Runs [command] with streamed output, for npm, and stops the whole process
  /// tree through [_terminate] when it overruns.
  Future<_HostStreamResult> _runStreaming(
    HostCommand command, {
    required Map<String, String> environment,
    required String workingDirectory,
    required Duration timeout,
    required String failureCode,
    void Function(String line)? onLine,
  }) async {
    final process = await _startProcess(
      command,
      environment: environment,
      workingDirectory: workingDirectory,
      failureCode: failureCode,
    );
    final stdout = <String>[];
    final stderr = <String>[];
    final stdoutDone = _collectLines(process.stdout, stdout, onLine);
    final stderrDone = _collectLines(process.stderr, stderr, onLine);
    final int exitCode;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      await _terminate(process);
      throw LocalRuntimeException(
        failureCode,
        'timed out after ${timeout.inMinutes} min',
      );
    }
    await Future.wait<void>(<Future<void>>[stdoutDone, stderrDone])
        .timeout(const Duration(seconds: 5), onTimeout: () => const <void>[]);
    return _HostStreamResult(
      exitCode: exitCode,
      stdout: stdout,
      stderr: stderr,
    );
  }

  /// Reads [stream] into [lines], handing every line to [onLine]. A trailing
  /// line without a newline is still delivered by [LineSplitter].
  Future<void> _collectLines(
    Stream<List<int>> stream,
    List<String> lines,
    void Function(String line)? onLine,
  ) {
    final done = Completer<void>();
    stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            lines.add(line);
            onLine?.call(line);
          },
          onError: (Object _) {},
          onDone: done.complete,
          cancelOnError: false,
        );
    return done.future;
  }

  /// Streams [stream] to [onLine] without keeping it: used for the server's
  /// long-lived output.
  void _pipeLines(Stream<List<int>> stream, void Function(String line) onLine) {
    stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(onLine, onError: (Object _) {}, cancelOnError: false);
  }

  /// Stops the server and whatever it spawned: `taskkill /T /F` on Windows
  /// (where the batch shim makes the server a grandchild), SIGTERM on Unix and
  /// SIGKILL after five unresponsive seconds. The process handle is cleared by
  /// [stop]; this only brings the tree down.
  Future<void> _terminate(Process process) async {
    final pid = process.pid;
    if (_windows) {
      // `dsh web` runs through a batch shim, so the direct child is cmd.exe and
      // the server is its child: a plain kill would orphan the server and
      // leave the port bound. taskkill /T takes the whole tree down; Windows
      // has no graceful signal for a console process to honour first.
      try {
        await Process.run(
          'taskkill',
          <String>['/pid', '$pid', '/T', '/F'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        ).timeout(const Duration(seconds: 10));
      } on Object {
        // taskkill may be unavailable; the kills below are the fallback.
      }
    } else {
      try {
        process.kill();
      } on ProcessException {
        // Already gone.
      }
      try {
        await process.exitCode.timeout(const Duration(seconds: 5));
        return;
      } on TimeoutException {
        // The child ignored the polite signal; force it.
      }
    }
    try {
      process.kill(ProcessSignal.sigkill);
    } on ProcessException {
      // Already gone.
    }
    try {
      Process.killPid(pid, ProcessSignal.sigkill);
    } on ProcessException {
      // Already gone.
    }
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      // Nothing else Dart can do on the host; the next start rebinds a port.
    }
  }

  /// Sends a line to the log and tells the controller when the server exits on
  /// its own, so a crash is visible instead of a screen that still claims the
  /// server is running.
  Future<void> _watchServerExit(
    Process process,
    void Function(String line) handleLine,
    void Function(int exitCode)? onServerExit,
  ) async {
    final exitCode = await process.exitCode;
    if (!identical(_serverProcess, process)) return;
    _serverExitCode = exitCode;
    handleLine('[dsh web exited with code $exitCode]');
    // A stop() clears _serverProcess before terminating the child, so reaching
    // this point means the app did not ask for the exit.
    onServerExit?.call(exitCode);
  }

  // ----------------------------------------------------------------- facts

  /// The Node commands the runtime facts talk about, cached per deployment so
  /// the management screen does not spawn fresh processes for every refresh.
  Future<_NodeFacts> _readFacts() async {
    final cached = _facts;
    if (cached != null) return cached;
    final portable = await _installedPortableNode();
    final systemNode = await _systemNode();
    final _NodeFacts facts = (
      node: portable ?? systemNode,
      systemNode: systemNode,
    );
    _facts = facts;
    return facts;
  }

  /// The newest LTS version a portable install would download, when it can be
  /// known without downloading: the setup screen's "will be installed" line.
  /// Best effort and cached; a failed lookup leaves it unreported.
  Future<String?> _nodeTargetVersion() =>
      _nodeTargetFuture ??= _resolveNodeTarget();

  Future<String?> _resolveNodeTarget() async {
    final platform = hostNodePlatform(_platform);
    final arch = await _hostArch();
    if (platform == null || arch == null) return null;
    try {
      final indexJson = await _fetchText(Uri.parse(_nodeIndexUrl))
          .timeout(const Duration(seconds: 10));
      final release = core.pickLatestLtsNode(
        indexJson,
        platform: platform,
        arch: arch,
      );
      if (release == null) return null;
      // Never promise a Node the installer would refuse (linux-armv7l has no
      // LTS new enough for DSH).
      return core.nodeVersionIsUsable(release.version) ? release.version : null;
    } on Object {
      return null;
    }
  }

  void _invalidateFacts() {
    _facts = null;
    _distroOptions = null;
    _nodeTargetFuture = null;
  }

  /// The host architecture, memoized: Windows reports it in the environment,
  /// every other desktop gets it from `uname -m`.
  Future<String?> _hostArch() async {
    final cached = _archFuture;
    if (cached != null) return cached;
    final probe = _detectArch();
    _archFuture = probe;
    final arch = await probe;
    // A failed `uname` must not poison the cache for the whole session: the
    // next probe (after Node is installed, say) may answer.
    if (arch == null) _archFuture = null;
    return arch;
  }

  Future<String?> _detectArch() async {
    final override = _archOverride;
    if (override != null) return normalizeHostArch(override) ?? override;
    final fromEnvironment = hostArchFromEnvironment(_platform, _environment);
    if (fromEnvironment != null) return fromEnvironment;
    if (_windows) return null;
    final result = await _run(
      const HostCommand('uname', <String>['-m']),
      environment: _environment,
    );
    if (result == null || result.exitCode != 0) return null;
    return normalizeHostArch(processStdout(result));
  }

  /// Free bytes on the volume that holds the deployment, best effort.
  ///
  /// `dart:io` exposes no `StatVFS`, so Unix asks `df`; Windows returns null
  /// rather than shelling out for an informational number.
  Future<int?> _diskFreeBytes() async {
    if (_windows) return null;
    // Before the first install the deployment root does not exist yet; the
    // app support directory above it is on the same volume.
    var target = _layout.support;
    if (!await target.exists()) target = target.parent;
    final result = await _run(
      HostCommand('df', <String>['-P', '-k', target.path]),
      environment: _environment,
      timeout: const Duration(seconds: 5),
    );
    if (result == null || result.exitCode != 0) return null;
    final lines = const LineSplitter().convert(processStdout(result));
    if (lines.length < 2) return null;
    final fields = lines.last.trim().split(RegExp(r'\s+'));
    if (fields.length < 4) return null;
    final kilobytes = int.tryParse(fields[3]);
    return kilobytes == null ? null : kilobytes * 1024;
  }

  // --------------------------------------------------------------- helpers

  Future<String?> _runVersionCommand(
    HostCommand command, {
    _NodeRuntime? node,
    Duration timeout = _probeTimeout,
  }) async {
    final result = await _run(
      command,
      environment: _commandEnvironment(node),
      timeout: timeout,
    );
    if (result == null || result.exitCode != 0) return null;
    final stdout = firstVersionLine(processStdout(result));
    if (stdout != null) return stdout;
    return firstVersionLine(processStderr(result));
  }

  Map<String, String> _commandEnvironment(_NodeRuntime? node) =>
      buildChildEnvironment(
        base: _environment,
        pathPrefixes: _pathPrefixes(node),
        home: _layout.home.path,
        dshHome: _layout.dshHome.path,
        windows: _windows,
      );

  /// PATH entries for a child: the chosen Node first (so the launcher's
  /// `#!/usr/bin/env node` finds the same Node), then the npm-global bin.
  List<String> _pathPrefixes(_NodeRuntime? node) {
    final prefixes = <String>[];
    final directory = node?.executableDirectory;
    if (directory != null) prefixes.add(directory);
    prefixes.add(_layout.npmGlobalBin.path);
    return prefixes;
  }

  LocalRuntimeException _asRuntimeError(LocalStep step, Object error) {
    if (error is LocalRuntimeException) return error;
    return LocalRuntimeException(_fallbackCode(step), _brief(error));
  }

  String _fallbackCode(LocalStep step) => switch (step) {
    LocalStep.node => 'node_download_failed',
    LocalStep.dsh || LocalStep.office => 'dsh_install_failed',
    LocalStep.check => 'dsh_version_failed',
    LocalStep.runtime ||
    LocalStep.rootfs ||
    LocalStep.base => 'unsupported_platform',
  };

  /// Short technical detail for a failure, never a credential.
  String _brief(Object error) {
    if (error is LocalRuntimeException) return error.detail ?? error.code;
    if (error is DownloadChecksumException) return 'SHA-256 mismatch';
    if (error is TextFetchException) return error.problem;
    if (error is FileSystemException) {
      return error.osError?.message ?? error.message;
    }
    if (error is ProcessException) return error.message;
    if (error is SocketException) return error.message;
    if (error is HttpException) return error.message;
    if (error is TimeoutException) return 'timed out';
    return '$error';
  }

  Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) await entity.delete(recursive: true);
    } on FileSystemException {
      // Best effort: a staging leftover never blocks the next install.
    }
  }

  /// The single directory inside [parent], or null when the archive layout is
  /// not the expected one.
  Future<Directory?> _onlyDirectory(Directory parent) async {
    Directory? found;
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is! Directory) return null;
      if (found != null) return null;
      found = entity;
    }
    return found;
  }

  void _emit(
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

/// One Node.js installation child commands run through: the system's own, or
/// a portable copy the runtime unpacked.
final class _NodeRuntime {
  const _NodeRuntime({
    required this.nodeExecutable,
    required this.npmExecutable,
    required this.version,
    required this.portable,
    this.npmArgumentsPrefix = const <String>[],
    this.executableDirectory,
  });

  /// The `node` path (absolute for a portable build, a PATH name for the
  /// system's).
  final String nodeExecutable;

  /// The executable that runs npm: `npm` itself, or `node` on Windows where
  /// the bundled CLI runs without the `.cmd` shim.
  final String npmExecutable;

  /// Arguments placed before npm's own, for the bundled CLI entry point.
  final List<String> npmArgumentsPrefix;

  /// The version the executable reported.
  final String version;

  /// Whether this is a portable build inside the deployment.
  final bool portable;

  /// The directory to put first on PATH, or null when the system PATH already
  /// resolves this installation.
  final String? executableDirectory;

  HostCommand node(List<String> arguments) =>
      HostCommand(nodeExecutable, arguments);

  HostCommand npm(List<String> arguments) =>
      HostCommand(npmExecutable, <String>[...npmArgumentsPrefix, ...arguments]);
}

/// The cached runtime facts: which Node the runtime uses, and whether the
/// system one was usable.
typedef _NodeFacts = ({_NodeRuntime? node, _NodeRuntime? systemNode});

/// One finished streaming command: its exit code and its captured output.
final class _HostStreamResult {
  const _HostStreamResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final List<String> stdout;
  final List<String> stderr;
}
