// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/foundation.dart';

import 'runtime.dart';

/// Reads one metadata document (the npm registry, a release index).
typedef TextFetcher = Future<String> Function(Uri url);

/// The app-side state machine for the one local Harness deployment.
///
/// It owns the visible state — phase, provisioning steps, the server handle,
/// versions, the log ring — and calls the platform [LocalEnvironmentRuntime]
/// for everything that touches the environment. The model persists the chosen
/// port, distribution and environment variables through [persist]; the
/// controller never writes the book itself.
final class LocalController extends ChangeNotifier {
  /// Creates a controller over [runtime] with the stored [config].
  LocalController({
    required LocalEnvironmentConfig config,
    required LocalEnvironmentRuntime runtime,
    required Future<void> Function(LocalEnvironmentConfig config) persist,
    required TextFetcher fetchText,
    DateTime Function()? clock,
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
       _clock = clock ?? DateTime.now {
    _seedSteps();
  }

  final LocalEnvironmentRuntime _runtime;
  final Future<void> Function(LocalEnvironmentConfig config) _persist;
  final TextFetcher _fetchText;
  final DateTime Function() _clock;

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
  bool _busy = false;
  bool _disposed = false;
  bool _updateAvailable = false;
  bool _distrosLoaded = false;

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

  /// Whether the environment is installed and DSH is present.
  bool get installed =>
      _phase == LocalPhase.ready ||
      _phase == LocalPhase.starting ||
      _phase == LocalPhase.running;

  /// Whether the server is up.
  bool get running => _phase == LocalPhase.running && _server != null;

  /// The URL of the running server, if any.
  Uri? get serverUri => _server?.uri;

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
      if (!probe.supported) {
        _phase = LocalPhase.unsupported;
        _versions = const LocalVersions();
      } else if (probe.rootfsReady) {
        // A prewarm may already be booting; do not step on its phase.
        if (_server == null && _phase != LocalPhase.starting) {
          _phase = LocalPhase.ready;
        }
        _versions = await _readVersions();
      } else {
        _phase = LocalPhase.notInstalled;
        _versions = const LocalVersions();
      }
      _errorCode = null;
      _errorDetail = null;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('unknown', error.toString());
    } finally {
      _busy = false;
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
      _errorCode = null;
      _errorDetail = null;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
    } on Object catch (error) {
      _fail('distro_list_failed', error.toString());
    } finally {
      _notify();
    }
  }

  /// Provisions the environment with [distroId] (or the stored/default one).
  ///
  /// The book already owns this local assistant; a failed install is left in
  /// place so the user can retry, and never deletes a working rootfs.
  Future<void> install({String? distroId}) async {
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
      if (chosen != null && chosen != _config.distroId) {
        _config = _config.copyWith(distroId: chosen);
        await _persist(_config);
      }
      await _runtime.install(
        distroId: _config.distroId,
        onEvent: _onDeployEvent,
      );
      _probe = await _runtime.probe();
      _versions = await _readVersions();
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

  /// Reinstalls the DSH package from npm's `latest` tag and restarts the
  /// server when it was running.
  Future<void> updateDsh() async {
    if (_busy || !installed) return;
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
      _errorCode = null;
      _errorDetail = null;
    } on Object catch (error) {
      // An update check is optional; an offline device keeps the last answer.
      _latestDsh = null;
      _updateAvailable = false;
      _errorCode = 'update_check_failed';
      _errorDetail = error.toString();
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

  Future<LocalServer> _start() async {
    _phase = LocalPhase.starting;
    _errorCode = null;
    _errorDetail = null;
    _notify();
    try {
      final server = await _runtime.start(
        port: _config.port,
        environment: _config.environment,
        onLog: _onLog,
      );
      _server = server;
      _phase = LocalPhase.running;
      _notify();
      return server;
    } on LocalRuntimeException catch (error) {
      _fail(error.code, error.detail);
      rethrow;
    } on Object catch (error) {
      _fail('dsh_start_failed', error.toString());
      throw LocalRuntimeException('dsh_start_failed', error.toString());
    } finally {
      _notify();
    }
  }

  /// Stops `dsh web`, keeping the environment.
  Future<void> stop() async {
    if (_server == null) {
      if (_phase == LocalPhase.running) {
        _phase = LocalPhase.ready;
        _notify();
      }
      return;
    }
    await _stopServer();
    _notify();
  }

  /// Stops and starts again; used after changing the port.
  Future<void> restart() async {
    await stop();
    await start();
  }

  /// Changes the stored configuration. A port change restarts a running
  /// server so the browser's address stays truthful.
  Future<void> configure(LocalEnvironmentConfig next) async {
    if (_busy) return;
    final portChanged = next.port != _config.port;
    _config = next;
    await _persist(next);
    _notify();
    if (portChanged && running) {
      await restart();
    }
  }

  /// Deletes the environment and everything in it. The caller confirms first;
  /// this is the only operation that removes user files.
  Future<void> removeDeployment() async {
    if (_busy) return;
    _busy = true;
    try {
      await _stopServer();
      await _runtime.remove();
      _server = null;
      _versions = const LocalVersions();
      _probe = await _runtime.probe();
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
    try {
      await _runtime.stop();
    } on Object {
      // The process may already be gone; the UI still moves on.
    }
    _server = null;
    if (_phase == LocalPhase.running || _phase == LocalPhase.starting) {
      _phase = _probe?.rootfsReady ?? true
          ? LocalPhase.ready
          : LocalPhase.notInstalled;
    }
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
