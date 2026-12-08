// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/foundation.dart';

import 'network.dart';
import 'runtime.dart';
import 'server_record.dart';

/// Reads one metadata document (the npm registry, a release index).
typedef TextFetcher = Future<String> Function(Uri url);

/// The app-side state machine for the one local Harness deployment.
///
/// It owns the visible state — phase, provisioning steps, the server handle,
/// versions, the log ring — and calls the platform [LocalEnvironmentRuntime]
/// for everything that touches the environment. The model persists the chosen
/// port, distribution and environment variables through [persist]; the
/// controller never writes the book itself.
///
/// A running server's port may also be remembered in an optional
/// [LocalServerRecordStore]. Android's background running keeps the process
/// alive past the Flutter engine, so the next controller can adopt a server the
/// previous one started instead of starting a second `dsh web`.
final class LocalController extends ChangeNotifier {
  /// Creates a controller over [runtime] with the stored [config].
  ///
  /// [serverRecords] remembers the running server for the next engine restart;
  /// without a store nothing is persisted. [serverCheck] validates a saved port
  /// and defaults to [localHarnessAnswers].
  LocalController({
    required LocalEnvironmentConfig config,
    required LocalEnvironmentRuntime runtime,
    required Future<void> Function(LocalEnvironmentConfig config) persist,
    required TextFetcher fetchText,
    DateTime Function()? clock,
    LocalServerRecordStore? serverRecords,
    LocalServerCheck? serverCheck,
    // The config stays private: [config] is the read-only view.
    // ignore: prefer_initializing_formals
  }) : _config = config,
       // The dependencies stay private; tests inject them through this
       // constructor, but the controller's surface is its state.
       // ignore: prefer_initializing_formals
       _runtime = runtime,
       // ignore: prefer_initializing_formals
       _persist = persist,
       // ignore: prefer_initializing_formals
       _fetchText = fetchText,
       _clock = clock ?? DateTime.now,
       // ignore: prefer_initializing_formals
       _serverRecords = serverRecords,
       _serverCheck = serverCheck ?? localHarnessAnswers {
    _seedSteps();
  }

  final LocalEnvironmentRuntime _runtime;
  final Future<void> Function(LocalEnvironmentConfig config) _persist;
  final TextFetcher _fetchText;
  final DateTime Function() _clock;

  /// Where a running server is remembered, when this build persists one.
  final LocalServerRecordStore? _serverRecords;

  /// How a saved port is validated before it is adopted.
  final LocalServerCheck _serverCheck;

  LocalEnvironmentConfig _config;
  LocalPhase _phase = LocalPhase.notInstalled;
  LocalProbe? _probe;
  LocalVersions _versions = const LocalVersions();
  LocalServer? _server;
  final Map<LocalStep, LocalDeployEvent> _steps = {};
  final List<String> _logs = [];
  final List<LocalDistroOption> _distros = [];
  String? _errorCode;
  String? _errorDetail;
  String? _latestDsh;
  Future<LocalServer>? _startInFlight;
  Future<void>? _refreshInFlight;
  Future<void>? _hydrateInFlight;
  LocalStartStage? _startStage;
  String? _startDetail;
  int? _pendingServerExit;
  Future<void> _recordWrites = Future<void>.value();
  bool _hydrated = false;
  bool _busy = false;
  bool _disposed = false;
  bool _updateAvailable = false;
  bool _distrosLoaded = false;
  bool _deployed = false;

  static const int _logLimit = 400;

  /// The stored configuration (port, distribution, environment variables).
  LocalEnvironmentConfig get config => _config;

  /// Which environment this device provisioned.
  LocalRuntimeKind get kind => _runtime.kind;

  /// A short platform label for the UI, e.g. `Android`.
  String get platformLabel => _runtime.platformLabel;

  /// Where the deployment is.
  LocalPhase get phase => _phase;

  /// What the runtime reported about the device, once [refresh] ran.
  LocalProbe? get probe => _probe;

  /// The latest known versions inside the environment.
  LocalVersions get versions => _versions;

  /// The running server, once [start] succeeded.
  LocalServer? get server => _server;

  /// The provisioning steps in plan order, with their latest state.
  List<LocalDeployEvent> get steps => List.unmodifiable(
    _plan.map(
      (step) =>
          _steps[step] ??
          LocalDeployEvent(step: step, state: LocalStepState.pending),
    ),
  );

  /// The server log, oldest first (the full install log lives here too).
  List<String> get logs => List.unmodifiable(_logs);

  /// The latest npm `latest` tag, once an update check ran.
  String? get latestDsh => _latestDsh;

  /// Whether npm has a newer DSH than the installed one.
  bool get updateAvailable => _updateAvailable;

  /// A stable reason code when [_errorCode] is set.
  String? get errorCode => _errorCode;

  /// A short technical detail for the last failure.
  String? get errorDetail => _errorDetail;

  /// Whether an install, update or lifecycle action is in flight.
  bool get busy => _busy;

  /// The distributions the user may choose from, once [loadDistros] ran.
  List<LocalDistroOption> get distros => List.unmodifiable(_distros);

  /// Whether [loadDistros] has completed.
  bool get distrosLoaded => _distrosLoaded;

  /// Whether the environment is installed on disk.
  ///
  /// Derived from the probe rather than the phase: a server that failed to
  /// start leaves the phase `failed`, but its rootfs and DSH package are still
  /// there, so the UI must offer Start again instead of a fresh install.
  bool get installed => _deployed;

  /// Whether the server is up.
  bool get running => _phase == LocalPhase.running && _server != null;

  /// The URL of the running server, if any.
  Uri? get serverUri => _server?.uri;

  /// Which part of a start is in flight, or null when no start is running.
  ///
  /// The starting hero renders this instead of the bare [LocalPhase.starting]
  /// word, so the copy names the work the device is actually doing: preparing
  /// the environment, then booting the server.
  LocalStartStage? get startStage => _startStage;

  /// The newest server output line seen while a start is in flight.
  ///
  /// Runtimes redact the launch token before it reaches this controller, so
  /// the line is safe to show. It is the honest detail under the stage word;
  /// null before the server printed anything, and cleared with the stage.
  String? get startDetail => _startDetail;

  /// Whether [hydrate] applied a readiness probe result.
  bool get hydrated => _hydrated;

  /// Re-reads the environment without changing it. Safe to call on every
  /// screen open; cheap.
  ///
  /// Concurrent callers share one probe: a prewarm running while the user taps
  /// connect must not let the tap see a half-refreshed phase.
  Future<void> refresh() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    final result = _refresh();
    _refreshInFlight = result;
    return result.whenComplete(() {
      if (identical(_refreshInFlight, result)) _refreshInFlight = null;
    });
  }

  Future<void> _refresh() async {
    // An install or update already owns the phase; a screen open must not
    // flip it to ready halfway through.
    if (_busy) return;
    _busy = true;
    try {
      final probe = await _runtime.probe();
      _probe = probe;
      _deployed = probe.supported && probe.rootfsReady;
      // A refresh explains the environment, it does not erase the failure
      // that brought the user here: a failed start stays failed (with its
      // sentence and Retry) until a start actually succeeds. An unsupported
      // device, however, is a different answer and drops the old failure.
      final keepFailure = _phase == LocalPhase.failed && probe.supported;
      if (!probe.supported) {
        _phase = LocalPhase.unsupported;
        _versions = const LocalVersions();
      } else if (probe.rootfsReady) {
        // A prewarm may already be booting; do not step on its phase.
        if (!keepFailure && _server == null && _phase != LocalPhase.starting) {
          _phase = LocalPhase.ready;
        }
        _versions = await _readVersions();
      } else {
        if (!keepFailure) _phase = LocalPhase.notInstalled;
        _versions = const LocalVersions();
      }
      if (!keepFailure) {
        _errorCode = null;
        _errorDetail = null;
      }
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('unknown', error.toString());
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Reads whether an environment exists, before the first frame.
  ///
  /// [refresh] also reads the versions, and on the mobile runtimes that read can
  /// spawn a guest command — exactly the startup cost that made the home screen
  /// feel slow. The screen only needs the readiness answer, which a probe
  /// returns without touching the environment, so this deliberately stops
  /// after [LocalEnvironmentRuntime.probe].
  ///
  /// A prewarm, an install or a start already owns the phase; applying a probe
  /// result then would flip the screen back to ready while `dsh web` is
  /// booting, so this returns without touching anything.
  Future<void> hydrate() {
    final inFlight = _hydrateInFlight;
    if (inFlight != null) return inFlight;
    final result = _hydrate();
    _hydrateInFlight = result;
    return result.whenComplete(() {
      if (identical(_hydrateInFlight, result)) _hydrateInFlight = null;
    });
  }

  /// Whether a cheap hydration read may apply its result right now.
  ///
  /// [LocalPhase.starting] is checked as well as the two futures because
  /// [start] sets the phase synchronously before its in-flight future is
  /// published.
  bool get _canHydrate =>
      !_busy && _startInFlight == null && _phase != LocalPhase.starting;

  Future<void> _hydrate() async {
    if (!_canHydrate) return;
    try {
      final probe = await _runtime.probe();
      // An install or a start may have begun while the probe ran; its phase is
      // newer than this read, so drop the stale answer.
      if (!_canHydrate) return;
      _probe = probe;
      _deployed = probe.supported && probe.rootfsReady;
      if (!probe.supported) {
        _phase = LocalPhase.unsupported;
        _versions = const LocalVersions();
      } else if (probe.rootfsReady) {
        // A running server keeps the running phase; only a stopped deployment
        // becomes ready. The versions are not read here on purpose; the caller
        // follows up with refresh() in the background when it needs them.
        if (_server == null) _phase = LocalPhase.ready;
      } else {
        _phase = LocalPhase.notInstalled;
        _versions = const LocalVersions();
      }
      _errorCode = null;
      _errorDetail = null;
      _hydrated = true;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('unknown', error.toString());
    } finally {
      _notify();
    }
  }

  /// Reads the selectable distributions (Android queries Ubuntu releases;
  /// desktop and iOS return their one option). Cached in memory.
  Future<void> loadDistros() async {
    if (_distrosLoaded) return;
    try {
      _distros
        ..clear()
        ..addAll(await _runtime.distros());
      _distrosLoaded = true;
      // A discovery failure is not a deployment failure; a later success only
      // clears the discovery error, never a broken install or server.
      if (_isDiscoveryError(_errorCode)) {
        _errorCode = null;
        _errorDetail = null;
      }
    } on LocalRuntimeException catch (error) {
      _recordDiscoveryFailure(error.code, error.detail);
    } on Object catch (error) {
      _recordDiscoveryFailure('distro_list_failed', error.toString());
    } finally {
      _notify();
    }
  }

  /// Records a discovery problem only when it is the most useful sentence on
  /// screen. A failed install or start must not be replaced by an offline
  /// release list (and then cleared by its next successful read).
  void _recordDiscoveryFailure(String code, String? detail) {
    if (_phase == LocalPhase.failed &&
        _errorCode != null &&
        !_isDiscoveryError(_errorCode)) {
      return;
    }
    _errorCode = code;
    _errorDetail = detail;
  }

  static bool _isDiscoveryError(String? code) {
    if (code == null) return false;
    final normalized = code.toLowerCase();
    return normalized.contains('distro') ||
        normalized.contains('release') ||
        normalized.contains('github');
  }

  /// Provisions the environment with [distroId] (or the stored/default one).
  ///
  /// The book already owns this local assistant; a failed install is left in
  /// place so the user can retry, and never deletes a working rootfs.
  Future<void> install({String? distroId, bool? withOffice}) async {
    if (_busy) return;
    // A prewarm may be booting the old environment. Installing over it would
    // race two runtimes on one rootfs; finish the boot, then replace it.
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // The install replaces whatever the failed boot left.
      }
    }
    if (_busy) return;
    _busy = true;
    _errorCode = null;
    _errorDetail = null;
    _logs.clear();
    _seedSteps();
    final wasRunning = running;
    if (wasRunning) await _stopServer();
    _phase = LocalPhase.installing;
    _notify();
    try {
      final chosen = _chooseDistro(distroId);
      final chosenOffice = withOffice ?? _config.withOffice;
      if ((chosen != null && chosen != _config.distroId) ||
          chosenOffice != _config.withOffice) {
        _config = _config.copyWith(
          distroId: chosen ?? _config.distroId,
          withOffice: chosenOffice,
        );
        await _persist(_config);
      }
      await _runtime.install(
        distroId: _config.distroId,
        withOffice: _config.withOffice,
        onEvent: _onDeployEvent,
      );
      _probe = await _runtime.probe();
      _versions = await _readVersions();
      _deployed = true;
      _phase = LocalPhase.ready;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('install_failed', error.toString());
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Installs optional document tools into an already deployed environment.
  Future<void> installOffice() async {
    if (_busy || !installed) return;
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // The install still proceeds; the boot's failure is stale.
      }
    }
    if (_busy) return;
    _busy = true;
    _errorCode = null;
    _errorDetail = null;
    _steps.clear();
    _seedSteps();
    final wasRunning = running;
    _notify();
    try {
      if (wasRunning) await _stopServer();
      await _runtime.installOffice(onEvent: _onDeployEvent);
      _versions = await _readVersions();
      if (!_config.withOffice) {
        _config = _config.copyWith(withOffice: true);
        await _persist(_config);
      }
      if (wasRunning) await start();
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('office_install_failed', error.toString());
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Reinstalls the DSH package from npm's `latest` tag and restarts the
  /// server when it was running.
  Future<void> updateDsh() async {
    if (_busy || !installed) return;
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // The update still replaces the package; the boot's failure is stale.
      }
    }
    if (_busy) return;
    _busy = true;
    _errorCode = null;
    _errorDetail = null;
    _steps.clear();
    _seedSteps();
    final wasRunning = running;
    _notify();
    try {
      if (wasRunning) await _stopServer();
      await _runtime.updateDsh(onEvent: _onDeployEvent);
      _versions = await _readVersions();
      _updateAvailable = false;
      _latestDsh = null;
      if (wasRunning) await start();
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('update_failed', error.toString());
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Asks npm for the current `latest` tag and records whether it is newer
  /// than what is installed. Uses the runtime's registry document parser so
  /// the check costs one small request.
  Future<void> checkUpdate() async {
    if (!installed) return;
    try {
      final body = await _fetchText(
        Uri.parse('https://registry.npmjs.org/@deepseek-ai%2Fdsh'),
      );
      final latest = parseDshRegistry(body);
      final update = checkDshUpdate(installed: _versions.dsh, latest: latest);
      _latestDsh = update.latest;
      _updateAvailable = update.available;
      // Clearing here used to hide a failed start: the version check runs on
      // screen open and has no say over whether the server booted.
      final code = _errorCode?.toLowerCase() ?? '';
      if (code.contains('update_check')) {
        _errorCode = null;
        _errorDetail = null;
      }
    } on Object catch (error) {
      // An update check is optional; an offline device keeps the last answer.
      _latestDsh = null;
      _updateAvailable = false;
      // A failure to reach npm must not replace a server/install failure with
      // a less useful sentence.
      if (_phase != LocalPhase.failed) {
        _errorCode = 'update_check_failed';
        _errorDetail = error.toString();
      }
    } finally {
      _notify();
    }
  }

  /// Starts `dsh web` if it is not already up, and returns its handle.
  ///
  /// Throws [LocalRuntimeException] with `environment_not_ready` when the
  /// environment was never installed; the caller turns that into a setup
  /// prompt instead of a connection failure.
  Future<LocalServer> ensureRunning() async {
    final current = _server;
    if (current != null && _phase == LocalPhase.running) return current;
    if (!installed) {
      throw const LocalRuntimeException(
        'environment_not_ready',
        'install the local environment first',
      );
    }
    return start();
  }

  /// Starts `dsh web`.
  ///
  /// Concurrent callers share one launch: a prewarm that is still booting and
  /// a user tap must not race two `dsh web` processes onto the same port.
  Future<LocalServer> start() {
    final current = _server;
    if (current != null && _phase == LocalPhase.running) {
      return Future<LocalServer>.value(current);
    }
    final inFlight = _startInFlight;
    if (inFlight != null) return inFlight;
    final result = _start();
    _startInFlight = result;
    return result.whenComplete(() {
      if (identical(_startInFlight, result)) _startInFlight = null;
    });
  }

  /// Warms the server while the user is reading the assistant screen.
  ///
  /// Silent by design: browsing the assistant must not open an error dialog,
  /// and the explicit start/connect path still reports failures through
  /// [phase]. A failure here leaves the phase failed, which is the same
  /// sentence the visible start would show.
  Future<void> prewarm() async {
    if (_disposed) return;
    // The launch path reads the versions in the background while the first
    // frame asks to warm. That read owns no phase and is not an install, so
    // wait it out: returning here would silently drop the warm exactly on the
    // slow platforms the eager start is meant to help.
    final versionRead = _refreshInFlight;
    if (versionRead != null) await versionRead;
    if (_disposed || busy || _phase == LocalPhase.installing) return;
    if (_server != null) return;
    if (!installed) {
      try {
        await refresh();
      } on Object {
        return;
      }
    }
    if (!installed || _server != null || busy || _disposed) return;
    try {
      await start();
    } on Object {
      // The phase carries the failure; the visible path explains it.
    }
  }

  /// Adopts a `dsh web` that outlived the previous Flutter engine.
  ///
  /// A controller remembers its server through [serverRecords]; background
  /// running keeps that server alive after the engine is gone, so a fresh
  /// launch has no handle for it. When the saved port still answers like a
  /// tokenless `dsh web`, adopting it prevents [start] from launching a second
  /// server on a new port and orphaning the first.
  ///
  /// A record that cannot be trusted is cleared and ignored: the environment is
  /// gone, the port answers nothing (or another program), or an install, a
  /// start or the user took over while the checks ran. Adoption never throws
  /// and never reports an error — a stale record must not turn a launch into a
  /// failed one; the caller simply starts a server.
  Future<void> adoptSavedServer() async {
    final records = _serverRecords;
    if (records == null || !_canAdopt) return;
    final record = await _readServerRecord(records);
    if (record == null || !_canAdopt) return;
    if (record.port < 1 || record.port > 65535) {
      // A store is an external boundary: an impossible port is a damaged
      // record, and building its URI would throw on the launch path.
      await _clearServerRecord();
      return;
    }
    if (!installed) {
      // The environment may have been deleted between two launches; the saved
      // port would then describe a server whose files are gone. One cheap
      // marker read is enough to tell, without booting the guest.
      final probe = await _probeForAdoption();
      if (!_canAdopt) return;
      if (probe == null || !probe.supported || !probe.rootfsReady) {
        await _clearServerRecord();
        return;
      }
    }
    final answers = await _savedServerAnswers(record.port);
    if (!answers) {
      // A start that began during the check owns the record from now on: it
      // writes its own port, or clears it when its start fails.
      if (!_canAdopt) return;
      await _clearServerRecord();
      return;
    }
    // A start, an install or the user's own stop may have begun while the port
    // was checked; their state is newer than the record this call read, so it
    // wins.
    if (!_canAdopt) return;
    _server = LocalServer(
      port: record.port,
      uri: record.uri,
      pid: record.pid,
      adopted: true,
    );
    _deployed = true;
    _phase = LocalPhase.running;
    _errorCode = null;
    _errorDetail = null;
    _notify();
  }

  /// Whether [adoptSavedServer] may still take over the controller.
  ///
  /// Checked again after every await: an install, a start or a stop that began
  /// while the saved port was being validated owns the state from then on.
  bool get _canAdopt =>
      !_disposed &&
      !_busy &&
      _startInFlight == null &&
      _server == null &&
      _phase != LocalPhase.installing &&
      _phase != LocalPhase.starting;

  Future<LocalServer> _start() async {
    if (_phase == LocalPhase.installing) {
      // The runtime is replacing the rootfs; booting from it now would race
      // the install and read a half-extracted tree.
      throw const LocalRuntimeException(
        'environment_not_ready',
        'the environment is being installed',
      );
    }
    _phase = LocalPhase.starting;
    // Before the runtime launches anything, the only honest copy is that the
    // app is preparing. The runtime reports `booting` once the server exists.
    _startStage = LocalStartStage.preparing;
    _startDetail = null;
    _errorCode = null;
    _errorDetail = null;
    _notify();
    try {
      final server = await _runtime.start(
        port: _config.port,
        environment: _config.environment,
        onLog: _onLog,
        onStage: _onStartStage,
        onServerExit: _onServerExit,
      );
      // The URL line and the process exit can arrive before this future
      // resolves; [onServerExit] remembers such an exit because the server was
      // not handed over yet. Returning it as running would leave the screen
      // pointing a WebView at a dead origin.
      final earlyExit = _pendingServerExit;
      _pendingServerExit = null;
      if (earlyExit != null) {
        _server = null;
        throw LocalRuntimeException(
          'dsh_exited',
          'dsh web exited with code $earlyExit',
        );
      }
      _server = server;
      _deployed = true;
      _phase = LocalPhase.running;
      // Fire and forget: the record is only useful if this engine dies without
      // stopping the server, and no caller waits for a disk write to connect.
      unawaited(_rememberServer(server));
      _notify();
      return server;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
      await _clearServerRecord();
      rethrow;
    } on Object catch (error) {
      _fail('dsh_start_failed', error.toString());
      await _clearServerRecord();
      throw LocalRuntimeException('dsh_start_failed', error.toString());
    } finally {
      // The stage describes a start in flight only; once the phase is running
      // or failed, the hero goes back to reading the phase itself. A pending
      // exit is only meaningful inside one start, so a failed start never
      // poisons the next one.
      _startStage = null;
      _startDetail = null;
      _pendingServerExit = null;
      _notify();
    }
  }

  /// Moves the stage forward from the runtime's callback.
  void _onStartStage(LocalStartStage stage) {
    // A callback that arrives after the start settled (the phase already moved
    // on) must not resurrect a stale stage on the running or failed screen.
    if (_phase != LocalPhase.starting || _startStage == stage) return;
    _startStage = stage;
    _notify();
  }

  /// The server exited without the app asking it to.
  ///
  /// The runtime only reports this for a process that died on its own: a
  /// runtime that retains the handle until a kill resolves marks a requested
  /// stop first, so its watcher can suppress this callback. An exit during
  /// [LocalPhase.starting]
  /// is remembered for [_start], because the runtime may have printed the URL
  /// in the same turn it died; the start must not then claim a dead server is
  /// running. Once running, the controller must stop claiming a live server, or
  /// the home screen keeps offering a WebView whose origin is gone.
  void _onServerExit(int exitCode) {
    if (_phase == LocalPhase.starting) {
      _pendingServerExit = exitCode;
      return;
    }
    if (_phase != LocalPhase.running || _server == null) return;
    _server = null;
    // The server the saved record points at is gone; the next launch must not
    // try to adopt it.
    unawaited(_clearServerRecord());
    _fail('dsh_exited', 'dsh web exited with code $exitCode');
    _notify();
  }

  /// Stops `dsh web`, keeping the environment.
  Future<void> stop() async {
    // A start in flight owns the process until it resolves; stopping first
    // would let its late handle resurrect a server the user just stopped.
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // Nothing to stop if the boot failed.
      }
    }
    if (_server == null) {
      if (_phase == LocalPhase.running || _phase == LocalPhase.failed) {
        _errorCode = null;
        _errorDetail = null;
        _phase = _deployed ? LocalPhase.ready : LocalPhase.notInstalled;
        _notify();
      }
      await _clearServerRecord();
      return;
    }
    await _stopServer();
    _notify();
  }

  /// Cancels a start that is still booting.
  ///
  /// A connect can be cancelled or its assistant deleted while the server is
  /// booting. Waiting for the runtime's full timeout would leave Cancel
  /// blocked for up to 90 seconds; signalling the runtime first makes the
  /// boot fail promptly, then the normal [stop] path clears the phase.
  Future<void> cancelStart() async {
    final booting = _startInFlight;
    if (booting == null) return;
    try {
      await _runtime.stop();
    } on Object {
      // The runtime may not have a process yet; the wait below still applies.
    }
    try {
      await booting;
    } on Object {
      // The cancelled boot reports the failure it was given.
    }
    await stop();
  }

  /// Stops and starts again; used after changing the port.
  Future<void> restart() async {
    await stop();
    await start();
  }

  /// Changes the stored configuration.
  ///
  /// A port or environment change restarts a running server: both are read
  /// when `dsh web` launches, and the browser and the guest would otherwise
  /// keep using the old address or the old variables.
  Future<void> configure(LocalEnvironmentConfig next) async {
    if (_busy) return;
    // A boot owns the process and reads the old config. Let it finish so the
    // restart below really uses the new port/environment instead of leaving a
    // server running with settings the screen no longer shows.
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // A failed boot has nothing to restart; the config is still stored.
      }
    }
    if (_busy) return;
    final portChanged = next.port != _config.port;
    final environmentChanged = !_sameEnvironment(next.env, _config.env);
    _config = next;
    await _persist(next);
    _notify();
    if ((portChanged || environmentChanged) && running) {
      await restart();
    }
  }

  static bool _sameEnvironment(List<EnvVar> a, List<EnvVar> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || a[i].value != b[i].value) return false;
    }
    return true;
  }

  /// Deletes the environment and everything in it. The caller confirms first;
  /// this is the only operation that removes user files.
  Future<void> removeDeployment() async {
    if (_busy) return;
    // Do not delete the rootfs out from under a boot: wait for its handle,
    // then stop it normally before removing the environment.
    final booting = _startInFlight;
    if (booting != null) {
      try {
        await booting;
      } on Object {
        // The failed boot left nothing to protect; removal still proceeds.
      }
    }
    if (_busy) return;
    _busy = true;
    try {
      await _stopServer();
      await _runtime.remove();
      _server = null;
      _versions = const LocalVersions();
      _probe = await _runtime.probe();
      _deployed = false;
      _phase = LocalPhase.notInstalled;
      _updateAvailable = false;
      _latestDsh = null;
      _logs.clear();
      _errorCode = null;
      _errorDetail = null;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('remove_failed', error.toString());
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// The sandbox file manager, once the environment is installed.
  Future<LocalFileSystem> files() async {
    if (!installed) {
      throw const LocalRuntimeException(
        'environment_not_ready',
        'install the local environment first',
      );
    }
    return _runtime.files();
  }

  /// Empties the visible log ring.
  void clearLogs() {
    _logs.clear();
    _notify();
  }

  /// The overall provisioning fraction, for the sheet's progress bar.
  double get progress {
    if (_steps.isEmpty) return 0;
    var done = 0.0;
    for (final entry in _steps.values) {
      done += switch (entry.state) {
        LocalStepState.done || LocalStepState.skipped => 1.0,
        LocalStepState.running => entry.fraction ?? 0.2,
        LocalStepState.pending => 0.0,
        LocalStepState.failed => 0.0,
      };
    }
    return (done / _steps.length).clamp(0.0, 1.0).toDouble();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_runtime.dispose());
    super.dispose();
  }

  List<LocalStep> get _plan => switch (_runtime.kind) {
    LocalRuntimeKind.host => const [
      LocalStep.node,
      LocalStep.dsh,
      LocalStep.office,
      LocalStep.check,
    ],
    LocalRuntimeKind.proot || LocalRuntimeKind.ish => LocalStep.values,
  };

  String? _chooseDistro(String? requested) {
    if (requested != null && requested.isNotEmpty) return requested;
    if (_config.distroId.isNotEmpty) return _config.distroId;
    return _runtime.defaultDistroId;
  }

  Future<LocalVersions> _readVersions() async {
    try {
      return await _runtime.versions();
    } on Object {
      return const LocalVersions();
    }
  }

  Future<void> _stopServer() async {
    final server = _server;
    if (server != null && server.adopted && server.pid != null) {
      // Adopted after an engine restart: this runtime never held the Process,
      // so its own stop() has nothing to kill. Signal the recorded pid.
      try {
        await _runtime.stopAdoptedServer(server.pid!);
      } on Object {
        // The server may already be gone.
      }
    }
    try {
      await _runtime.stop();
    } on Object {
      // The process may already be gone; the UI still moves on.
    }
    _server = null;
    // A server the user stopped must not be adopted after the next engine
    // restart, even though its process is gone by now anyway.
    await _clearServerRecord();
    if (_phase == LocalPhase.running || _phase == LocalPhase.starting) {
      _phase = _deployed ? LocalPhase.ready : LocalPhase.notInstalled;
    }
  }

  /// Reads the store for [adoptSavedServer]; a broken read is "no record".
  Future<LocalServerRecord?> _readServerRecord(
    LocalServerRecordStore records,
  ) async {
    try {
      return await records.read();
    } on Object {
      return null;
    }
  }

  /// Reads the readiness marker for [adoptSavedServer], or null when the
  /// runtime cannot answer.
  Future<LocalProbe?> _probeForAdoption() async {
    try {
      return await _runtime.probe();
    } on Object {
      return null;
    }
  }

  /// Runs the saved-port check for [adoptSavedServer]; a check that throws is a
  /// check that did not see a Harness.
  Future<bool> _savedServerAnswers(int port) async {
    try {
      return await _serverCheck(port);
    } on Object {
      return false;
    }
  }

  /// Saves [port] for the next engine, best effort.
  ///
  /// A failed write only costs one extra server start after the app process
  /// dies, never a failed launch, so the error is deliberately invisible.
  Future<void> _rememberServer(LocalServer server) {
    final records = _serverRecords;
    if (records == null) return Future<void>.value();
    return _writeServerRecord(
      records,
      LocalServerRecord(port: server.port, pid: server.pid),
    );
  }

  /// Clears the saved port, best effort; a stale record fails its own check on
  /// the next launch.
  Future<void> _clearServerRecord() {
    final records = _serverRecords;
    if (records == null) return Future<void>.value();
    return _writeServerRecord(records, null);
  }

  /// Writes one record change after the previous one settled.
  ///
  /// A stop that clears the record must not lose a race with the slower write
  /// of the start it interrupted: without the chain the earlier write could
  /// land last and resurrect a server that was already stopped.
  Future<void> _writeServerRecord(
    LocalServerRecordStore records,
    LocalServerRecord? record,
  ) {
    final operation = _recordWrites.then((_) async {
      try {
        await records.write(record);
      } on Object {
        // The next launch starts a server (or refuses the stale record)
        // instead, which is the same outcome one launch later.
      }
    });
    _recordWrites = operation;
    return operation;
  }

  void _onDeployEvent(LocalDeployEvent event) {
    final detail = event.detail;
    if (event.state == LocalStepState.running && detail != null) {
      _onLog(detail);
    }
    final previous = _steps[event.step];
    _steps[event.step] = LocalDeployEvent(
      step: event.step,
      state: event.state,
      fraction: event.fraction ?? previous?.fraction,
      detail: detail ?? previous?.detail,
    );
    _notify();
  }

  void _onLog(String line) {
    if (line.trim().isEmpty) return;
    final stamp = _clock().toLocal();
    final prefix =
        '${stamp.hour.toString().padLeft(2, '0')}:'
        '${stamp.minute.toString().padLeft(2, '0')}:'
        '${stamp.second.toString().padLeft(2, '0')}';
    _logs.add('$prefix  $line');
    if (_logs.length > _logLimit) {
      _logs.removeRange(0, _logs.length - _logLimit);
    }
    // While starting, the newest line is the detail under the stage word: it
    // says what the runtime is doing instead of leaving the user with a static
    // "Starting". Runtimes redact the launch token before calling this.
    if (_phase == LocalPhase.starting) _startDetail = line;
    _notify();
  }

  void _fail(String code, String? detail) {
    _errorCode = code;
    _errorDetail = detail;
    _phase = LocalPhase.failed;
    if (detail != null && detail.isNotEmpty) _onLog(detail);
  }

  void _seedSteps() {
    _steps.clear();
    for (final step in _plan) {
      _steps[step] = LocalDeployEvent(
        step: step,
        state: LocalStepState.pending,
      );
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }
}
