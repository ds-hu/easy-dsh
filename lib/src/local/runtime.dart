// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

// The runtime kind is part of the pure-Dart deployment contract (it is stored
// in the book), so it is defined once in the core package. Imported here for
// this file's interface and re-exported so every `src/local` file that imports
// the runtime contract can name it without a second import.
import 'package:easy_dsh_core/easy_dsh_core.dart' show LocalRuntimeKind;
export 'package:easy_dsh_core/easy_dsh_core.dart' show LocalRuntimeKind;

/// Where a local deployment is in its life.
enum LocalPhase {
  /// This build or platform cannot deploy DSH locally.
  unsupported,

  /// Nothing is installed yet (or it was removed).
  notInstalled,

  /// Provisioning the environment, Node and DSH.
  installing,

  /// Installed, and `dsh web` is not running.
  ready,

  /// `dsh web` is coming up.
  starting,

  /// `dsh web` printed its URL and is serving.
  running,

  /// The last attempt failed; the message explains it.
  failed,
}

/// The part of a start that is in flight, shown while the phase is
/// [LocalPhase.starting].
///
/// A `dsh web` start used to be one opaque wait: the screen said "Starting"
/// whether the device was still booting the environment or the server process
/// was already up and only its URL line was missing. The controller reports one
/// of these stages so the copy can name the work that is actually happening.
enum LocalStartStage {
  /// The app is getting the environment ready to launch the server: checking
  /// the root filesystem, booting the guest kernel, reserving the port, writing
  /// the workspace environment. No server process exists yet.
  ///
  /// The controller reports this itself at the very beginning of a start; a
  /// runtime never sends it through [LocalEnvironmentRuntime.start].
  preparing,

  /// The server process or guest command was launched, and the app is waiting
  /// for it to print its URL. This is the stage the runtime reports once the
  /// launch call returned.
  booting,
}

/// The provisioning steps shown in the deployment sheet.
enum LocalStep {
  /// The platform runtime (PRoot, iSH) itself.
  runtime,

  /// The Linux distribution image.
  rootfs,

  /// Base packages the runtime needs.
  base,

  /// Node.js and npm.
  node,

  /// The DSH package from npm.
  dsh,

  /// Optional document processing tools (LibreOffice Kit WASM engine).
  office,

  /// A final version check.
  check,
}

/// One step's state.
enum LocalStepState { pending, running, done, failed, skipped }

/// One event from [LocalEnvironmentRuntime.install] or `updateDsh`: a step
/// transition, or a line of command output for the log.
final class LocalDeployEvent {
  /// Creates a step event.
  const LocalDeployEvent({
    required this.step,
    required this.state,
    this.fraction,
    this.detail,
  });

  /// Creates a log line attributed to [step].
  const LocalDeployEvent.log(this.step, String this.detail)
    : state = LocalStepState.running,
      fraction = null;

  /// The step the event belongs to.
  final LocalStep step;

  /// The new state of that step.
  final LocalStepState state;

  /// How far the step is, 0 to 1, when it can be measured.
  final double? fraction;

  /// A command line, a version, or a short technical note.
  final String? detail;
}

/// One distribution a runtime can install, as offered in the version picker.
final class LocalDistroOption {
  /// Creates an option.
  const LocalDistroOption({
    required this.id,
    required this.label,
    required this.detail,
  });

  /// The stable identifier [LocalEnvironmentRuntime.install] accepts, e.g.
  /// `ubuntu-26.04.1`.
  final String id;

  /// The human name, e.g. `Ubuntu 26.04.1`.
  final String label;

  /// A short technical line, e.g. `arm64 · ~33 MB`.
  final String detail;
}

/// What the runtime says about the device without changing anything.
final class LocalProbe {
  /// Creates a probe result.
  const LocalProbe({
    required this.supported,
    this.unsupportedReason,
    this.rootfsReady = false,
    this.distroLabel,
    this.arch,
    this.diskBytes,
    this.sandboxPath,
    this.nodeVersion,
    this.nodeTarget,
  });

  /// Whether this runtime can work at all on this build.
  final bool supported;

  /// A stable reason code when [supported] is false.
  final String? unsupportedReason;

  /// Whether a usable root filesystem is already on disk.
  final bool rootfsReady;

  /// A human label for the installed distribution, e.g. `Ubuntu 26.04.1`.
  final String? distroLabel;

  /// The guest architecture, e.g. `arm64`.
  final String? arch;

  /// Free bytes on the volume that holds the environment, when known.
  final int? diskBytes;

  /// The sandbox path the file manager and DSH see. The desktop maps it onto
  /// its `<support>/home` directory, so the UI only ever shows guest paths.
  final String? sandboxPath;

  /// A Node.js version already available on the device or recorded in the
  /// installed environment, when the runtime can answer without a guest exec
  /// (desktop probes the host; iSH reads its install marker; PRoot reads its
  /// ready marker after provisioning).
  final String? nodeVersion;

  /// The Node.js version the runtime would download when provisioning, when
  /// that decision can be made without downloading (desktop reads the LTS
  /// index; PRoot/iSH know the pinned version they ship).
  final String? nodeTarget;
}

/// Versions inside the environment.
final class LocalVersions {
  /// Creates a version snapshot.
  const LocalVersions({
    this.node,
    this.npm,
    this.dsh,
    this.rootfs,
    this.arch,
    this.officeInstalled = false,
  });

  /// Node.js version, e.g. `v26.13.1`.
  final String? node;

  /// npm version.
  final String? npm;

  /// The installed `@deepseek-ai/dsh` version.
  final String? dsh;

  /// The distribution or rootfs version.
  final String? rootfs;

  /// The guest architecture.
  final String? arch;

  /// Whether optional document tools (LibreOffice Kit WASM engine) are installed.
  final bool officeInstalled;
}

/// A running `dsh web` inside the local environment.
final class LocalServer {
  /// Creates the handle.
  const LocalServer({
    required this.port,
    required this.uri,
    this.launchToken,
    this.pid,
    this.adopted = false,
  });

  /// The loopback port it bound.
  final int port;

  /// The origin the WebView opens, without the launch token.
  final Uri uri;

  /// The launch token from the printed URL, when the runtime captured it.
  final String? launchToken;

  /// The host process id, when the runtime can report one.
  ///
  /// Needed to stop a server adopted from a saved record after the engine
  /// restarted: no [Process] handle exists for it, only this id survived.
  final int? pid;

  /// Whether this handle was recovered from a saved port rather than started
  /// by the current runtime.
  final bool adopted;
}

/// The port the local Harness asks for when its configuration says automatic.
///
/// A stable port keeps the WebView origin — and with it the Harness's cookies
/// and local storage — across app restarts. The start path only falls back to
/// a free port when this one is already taken.
const int preferredLocalPort = 3080;

/// The loopback port to hand `dsh web`.
///
/// A user-chosen [configuredPort] wins; 0 asks for the automatic behaviour:
/// [preferredLocalPort] when it is free, otherwise a port the OS hands out.
Future<int> localStartPort(int configuredPort) async {
  if (configuredPort > 0) return configuredPort;
  if (await localPortIsFree(preferredLocalPort)) return preferredLocalPort;
  return await reserveLocalPort();
}

/// Whether [port] can be bound on loopback right now.
Future<bool> localPortIsFree(int port) async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await socket.close();
    return true;
  } on SocketException {
    return false;
  }
}

/// Reserves an ephemeral loopback port, then releases it for `dsh web`.
Future<int> reserveLocalPort() async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  } on SocketException catch (error) {
    throw LocalRuntimeException(
      'dsh_start_timeout',
      'could not reserve a loopback port: ${error.message}',
    );
  }
}

/// One row in the sandbox file manager.
final class LocalFileEntry {
  /// Creates a row.
  const LocalFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  /// The basename.
  final String name;

  /// The absolute path inside the environment.
  final String path;

  /// Whether this is a directory.
  final bool isDirectory;

  /// Bytes, 0 for directories.
  final int size;

  /// Last modification time.
  final DateTime modified;
}

/// The file manager and editor over one environment's sandbox.
abstract interface class LocalFileSystem {
  /// Lists [path], directories first, then names.
  Future<List<LocalFileEntry>> list(String path);

  /// Reads a text file.
  Future<String> readText(String path);

  /// Replaces a text file.
  Future<void> writeText(String path, String contents);

  /// Creates one directory.
  Future<void> createDirectory(String path);

  /// Renames or moves [from] to [to].
  Future<void> rename(String from, String to);

  /// Deletes [path], recursively for a directory.
  Future<void> delete(String path);

  /// Copies a file from the device into [directory].
  Future<void> importFile(File source, String directory);
}

/// A failure the controller maps to a sentence. [code] is stable; [detail] is
/// short technical text for the disclosure, never a secret.
final class LocalRuntimeException implements Exception {
  /// Creates the exception.
  const LocalRuntimeException(this.code, [this.detail]);

  /// A stable reason, e.g. `rootfs_download_failed`.
  final String code;

  /// Optional technical detail for the details line.
  final String? detail;

  @override
  String toString() =>
      'LocalRuntimeException($code${detail == null ? '' : ': $detail'})';
}

/// Why a sandbox file cannot be opened in the editor. [code] is stable.
enum LocalFileProblem { tooLarge, notText }

/// Thrown by [LocalFileSystem.readText] when the editor cannot show a file.
final class LocalFileException implements Exception {
  /// Creates the exception.
  const LocalFileException(this.problem, this.path);

  /// What is wrong with the file.
  final LocalFileProblem problem;

  /// The guest path, for the message.
  final String path;

  @override
  String toString() => 'LocalFileException(${problem.name}, $path)';
}

/// One platform's way to provision and run a local Harness.
///
/// The app-layer controller owns the state machine; an implementation only
/// knows how to execute things in its environment. Every method may throw: the
/// controller maps failures to a sentence and leaves the runtime reusable.
abstract interface class LocalEnvironmentRuntime {
  /// Which environment this is.
  LocalRuntimeKind get kind;

  /// A short platform label for the UI, e.g. `Android`.
  String get platformLabel;

  /// The default distribution for this runtime, e.g. `ubuntu-26.04.1`.
  String get defaultDistroId;

  /// The distributions this runtime can install, newest first.
  ///
  /// The UI asks for this once the user taps 本地部署; the ids are what
  /// [install] accepts. A runtime that has no choice to offer (iOS, whose
  /// Alpine image ships with the app) returns its single option. Discovered
  /// options are cached in memory, but a failed discovery may be retried by
  /// calling this again.
  Future<List<LocalDistroOption>> distros();

  /// Reads what is installed, without changing anything.
  Future<LocalProbe> probe();

  /// Provisions the environment, Node and the latest DSH. [onEvent] receives
  /// step transitions and log lines as they happen.
  Future<void> install({
    required String distroId,
    bool withOffice = false,
    required void Function(LocalDeployEvent event) onEvent,
  });

  /// Installs optional document tools into an already installed environment.
  Future<void> installOffice({
    required void Function(LocalDeployEvent event) onEvent,
  });

  /// Reinstalls the DSH package from npm's `latest` tag and leaves the
  /// environment's own data alone.
  Future<void> updateDsh({
    required void Function(LocalDeployEvent event) onEvent,
  });

  /// Starts `dsh web` on [port]; 0 asks for the automatic port
  /// ([preferredLocalPort] when it is free, else a free one). Returns once the
  /// server printed its URL. [onLog] receives every output line while the
  /// server runs; [environment] is added on top of the runtime's own.
  ///
  /// [onStage] reports the stage as it happens: implementations call it with
  /// [LocalStartStage.booting] once the server process or guest command was
  /// launched. [LocalStartStage.preparing] is owned by the controller and is
  /// never sent from here, so a runtime only needs to report the moment it can
  /// see the server itself.
  ///
  /// [onServerExit] fires only when the server started by this call exits on
  /// its own. A requested [stop] clears the runtime's process handle before it
  /// kills anything, so a shutdown the app asked for never reaches it. The
  /// controller uses this to stop claiming a dead server is running.
  Future<LocalServer> start({
    required int port,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    void Function(LocalStartStage stage)? onStage,
    void Function(int exitCode)? onServerExit,
  });

  /// Stops the server, if running. Idempotent.
  Future<void> stop();

  /// Stops a server adopted from a saved record.
  ///
  /// The current runtime has no [Process] handle for it, so this signals
  /// [pid] directly. Runtimes without a host process (iOS) do nothing.
  Future<void> stopAdoptedServer(int pid);

  /// Reads installed versions.
  Future<LocalVersions> versions();

  /// The sandbox file manager. Only valid once the environment is ready.
  Future<LocalFileSystem> files();

  /// Deletes the environment and everything in it. The controller confirms
  /// with the user first.
  Future<void> remove();

  /// Releases watchers and processes. Called when the app model is disposed.
  Future<void> dispose();
}
