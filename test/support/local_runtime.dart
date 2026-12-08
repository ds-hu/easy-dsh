// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh/src/local/runtime.dart';

/// A runtime that behaves like the real ones where the controller and the
/// app's wiring can observe it: a probe with a scripted answer, a start that
/// reports [LocalStartStage.booting] once its server "launches" and then waits
/// for the test to release it, and callbacks for the server's own exit.
///
/// The real runtimes need a device (PRoot, iSH, a host Node); this is the
/// shared test double for the code above them.
final class FakeLocalRuntime implements LocalEnvironmentRuntime {
  /// What [probe] answers.
  LocalProbe probeResult = const LocalProbe(supported: false);

  /// The distributions [distros] offers; the first one is the default.
  List<LocalDistroOption> distroOptions = const [
    LocalDistroOption(id: 'host', label: 'Test', detail: 'host'),
  ];

  /// When set, [versions] waits for it before answering.
  Completer<void>? versionsGate;

  Completer<void>? _startGate;
  void Function(String line)? _onLog;
  void Function(LocalStartStage stage)? _onStage;
  void Function(int exitCode)? _onServerExit;

  /// Whether [start] reports [LocalStartStage.booting] immediately.
  ///
  /// The real runtimes do; a test that wants to observe the controller's own
  /// first stage sets this to false and calls [reportStage] itself.
  bool reportBootingImmediately = true;

  /// How often [probe] ran.
  int probeCalls = 0;

  /// How often [start] ran.
  int startCalls = 0;

  /// How often [stop] ran.
  int stopCalls = 0;

  /// How often [versions] ran.
  int versionsCalls = 0;

  /// How often [install] ran.
  int installCalls = 0;

  /// The latest withOffice value passed to [install].
  bool lastInstallWithOffice = false;

  /// How often [installOffice] ran.
  int installOfficeCalls = 0;

  /// Whether [installOffice] completes instead of throwing [UnimplementedError].
  bool installOfficeEnabled = false;

  /// When set, [installOffice] throws it.
  Object? installOfficeError;

  /// How often [updateDsh] ran.
  int updateCalls = 0;

  /// How often [remove] ran.
  int removeCalls = 0;

  /// When set, [distros] throws it instead of answering.
  Object? distrosError;

  /// Whether [install] completes instead of throwing [UnimplementedError].
  bool installEnabled = false;

  /// When set, [install] throws it.
  Object? installError;

  /// Whether [updateDsh] completes instead of throwing [UnimplementedError].
  bool updateEnabled = false;

  /// When set, [updateDsh] throws it.
  Object? updateError;

  /// Pids passed to [stopAdoptedServer], in order.
  final List<int> stoppedAdoptedPids = <int>[];

  /// When true, [stop] fails an in-flight start the way a killed process
  /// would, so cancellation can be observed without a real runtime.
  bool failStartOnStop = false;

  /// When set, the fake reports the server exiting in the same turn its start
  /// future resolves: the URL line arrived, the process was already gone.
  bool exitOnReturn = false;

  /// The exit code reported when [exitOnReturn] is set.
  int exitCodeOnReturn = 1;

  /// Releases the in-flight start, as the real runtimes do when the server
  /// printed its URL.
  void finishStart() {
    _startGate?.complete();
    _startGate = null;
  }

  /// Fails the in-flight start the way a runtime fails after the server died
  /// before printing its URL.
  void failStart(LocalRuntimeException error) {
    _startGate?.completeError(error);
    _startGate = null;
  }

  /// Emits a server output line through the start's log callback.
  void emitLog(String line) => _onLog?.call(line);

  /// Reports a start stage through the start's stage callback.
  void reportStage(LocalStartStage stage) => _onStage?.call(stage);

  /// Reports the started server exiting on its own.
  void reportServerExit(int exitCode) => _onServerExit?.call(exitCode);

  @override
  LocalRuntimeKind get kind => LocalRuntimeKind.host;

  @override
  String get platformLabel => 'Test';

  @override
  String get defaultDistroId => 'host';

  @override
  Future<List<LocalDistroOption>> distros() async {
    final error = distrosError;
    if (error != null) throw error;
    return distroOptions;
  }

  @override
  Future<LocalProbe> probe() async {
    probeCalls++;
    return probeResult;
  }

  @override
  Future<void> install({
    required String distroId,
    bool withOffice = false,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    installCalls++;
    lastInstallWithOffice = withOffice;
    final error = installError;
    if (error != null) throw error;
    if (!installEnabled) throw UnimplementedError();
  }

  @override
  Future<void> installOffice({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    installOfficeCalls++;
    final error = installOfficeError;
    if (error != null) throw error;
    if (!installOfficeEnabled) throw UnimplementedError();
  }

  @override
  Future<void> updateDsh({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    updateCalls++;
    final error = updateError;
    if (error != null) throw error;
    if (!updateEnabled) throw UnimplementedError();
  }

  @override
  Future<LocalServer> start({
    required int port,
    required Map<String, String> environment,
    required void Function(String line) onLog,
    void Function(LocalStartStage stage)? onStage,
    void Function(int exitCode)? onServerExit,
  }) async {
    startCalls++;
    _onLog = onLog;
    _onStage = onStage;
    _onServerExit = onServerExit;
    // The real runtimes report booting right after the server process exists;
    // the gate below is the wait for its URL.
    if (reportBootingImmediately) onStage?.call(LocalStartStage.booting);
    final bound = port == 0 ? 3080 : port;
    final gate = _startGate = Completer<void>();
    await gate.future;
    if (exitOnReturn) onServerExit?.call(exitCodeOnReturn);
    return LocalServer(port: bound, uri: Uri.parse('http://127.0.0.1:$bound'));
  }

  @override
  Future<void> stopAdoptedServer(int pid) async {
    stoppedAdoptedPids.add(pid);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (failStartOnStop) {
      _startGate?.completeError(
        const LocalRuntimeException(
          'dsh_start_timeout',
          'the boot was cancelled',
        ),
      );
      _startGate = null;
    }
  }

  @override
  Future<LocalVersions> versions() async {
    versionsCalls++;
    await versionsGate?.future;
    return const LocalVersions();
  }

  @override
  Future<LocalFileSystem> files() async => throw UnimplementedError();

  @override
  Future<void> remove() async {
    removeCalls++;
  }

  @override
  Future<void> dispose() async {}
}
