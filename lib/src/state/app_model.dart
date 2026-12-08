// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;

import '../background/background_run.dart';
import '../connect/direct_session.dart';
import '../local/local_controller.dart';
import '../local/network.dart';
import '../local/runtime.dart';
import '../local/server_record.dart';
import '../platform/link_opener.dart';
import '../storage/appearance_store.dart';

/// Builds the tunnel driver for one plugin link. The app uses a real
/// [TunnelSession]; tests use a fake that pushes statuses into streams.
typedef PluginSessionFactory = SessionDriver Function(PluginLink link);

/// Resolves the platform's local environment runtime, or null when this build
/// cannot deploy DSH locally.
typedef LocalRuntimeResolver = Future<LocalEnvironmentRuntime?> Function();

/// Reads a tailcat address's public metadata. The app uses the library's local
/// parser; tests answer without one.
typedef AddressInspector = AddressInfo Function(String address);

/// The app's single source of state: the book of assistants, the one live
/// session, its probes, the local environment, and the intents the screens
/// send to it.
final class AppModel extends ChangeNotifier {
  /// Creates the model over a loaded or loadable [library].
  AppModel({
    required AssistantLibrary library,
    required PluginSessionFactory pluginSessions,
    required DirectProbeCheck directProbe,
    LocalRuntimeResolver? localRuntime,
    LocalServerRecordStore? localServerRecords,
    LocalServerCheck? localServerCheck,
    BackgroundRunController? background,
    TextFetcher fetchText = fetchTextFromNetwork,
    LinkOpener openLink = openInSystemBrowser,
    AddressInspector? inspector,
    DateTime Function()? clock,
    AppearanceStore? appearanceStore,
    // The injected dependencies stay private: callers shape the model through
    // its methods, not by reading its wiring back.
    // ignore: prefer_initializing_formals
  }) : _library = library,
       // ignore: prefer_initializing_formals
       _pluginSessions = pluginSessions,
       // ignore: prefer_initializing_formals
       _directProbe = directProbe,
       // ignore: prefer_initializing_formals
       _localRuntime = localRuntime,
       // ignore: prefer_initializing_formals
       _localServerRecords = localServerRecords,
       // ignore: prefer_initializing_formals
       _localServerCheck = localServerCheck,
       // ignore: prefer_initializing_formals
       _background = background,
       // ignore: prefer_initializing_formals
       _fetchText = fetchText,
       // ignore: prefer_initializing_formals
       _openLink = openLink,
       _inspector = inspector ?? describeAddress,
       _clock = clock ?? DateTime.now,
       // ignore: prefer_initializing_formals
       _appearanceStore = appearanceStore;

  final AssistantLibrary _library;
  final PluginSessionFactory _pluginSessions;
  final DirectProbeCheck _directProbe;
  final LocalRuntimeResolver? _localRuntime;
  final LocalServerRecordStore? _localServerRecords;
  final LocalServerCheck? _localServerCheck;
  final BackgroundRunController? _background;
  final TextFetcher _fetchText;
  final LinkOpener _openLink;
  final AddressInspector _inspector;
  final DateTime Function() _clock;
  final AppearanceStore? _appearanceStore;
  final ValueNotifier<ThemeMode> _themeMode = ValueNotifier<ThemeMode>(
    ThemeMode.system,
  );

  final List<StreamSubscription<Object?>> _subscriptions = [];
  final Map<String, AddressInfo> _addresses = {};
  final List<Duration> _latencyHistory = [];

  static const int _historyLimit = 60;

  bool _loading = true;
  BookFormatException? _loadError;

  /// The last answer the background controller was told, so log lines and
  /// probes that do not change whether the server is held cost nothing.
  bool _backgroundHeld = false;
  SessionDriver? _session;
  String? _sessionAssistantId;
  SessionStatus _status = const SessionStatus(phase: SessionPhase.idle);
  TunnelPath? _path;
  Duration? _relayPing;
  bool _busy = false;
  bool _disposed = false;

  /// Bumped whenever a connect is cancelled: every await in [connect] checks
  /// it before touching state, so a cancelled attempt cannot come back to life
  /// after the user detached or deleted the assistant.
  int _connectEpoch = 0;
  String? _connectingAssistantId;
  Future<void>? _connectInFlight;
  LocalController? _local;
  DshAssistant? _autoOpenRequest;
  bool _touchedThisSession = false;
  List<LocalDistroOption>? _localDistros;

  /// The assistants the user saved.
  AssistantBook get book => _library.book;

  /// Whether the stored book has been read yet.
  bool get loading => _loading;

  /// A damaged store, for the reset screen.
  BookFormatException? get loadError => _loadError;

  /// The assistant whose session is being shown, if any.
  DshAssistant? get sessionAssistant {
    final id = _sessionAssistantId;
    return id == null ? null : book.byId(id);
  }

  /// What the instrument shows.
  SessionStatus get status => _status;

  /// Where the session is.
  SessionPhase get phase => _status.phase;

  /// Whether the connection is up.
  bool get isOnline => _status.isOnline;

  /// The URL the Harness is reachable at, once online.
  ///
  /// A direct or local Harness may require a launch token to authenticate the
  /// first request; this getter is the tokenless address, for display and for
  /// reachability. Use [harnessUri] to actually open the Harness.
  Uri? get localUri => _status.localUri;

  /// The URL to open for the Harness, including its launch token when the
  /// session has one.
  ///
  /// Never rendered and never logged: the token in it is a process
  /// credential. The browser screen loads this URL first; the Harness answers
  /// by setting the cookie the rest of the session uses.
  Uri? get harnessUri => _status.launchUri ?? _status.localUri;

  /// The latest accepted probe.
  TunnelPath? get path => _path;

  /// The last probes, oldest first, for the sparkline.
  List<Duration> get latencyHistory => List.unmodifiable(_latencyHistory);

  /// The latest relay round-trip time, while relayed.
  Duration? get relayPing => _relayPing;

  /// Whether a connect or a disconnect is in flight from the UI's point of
  /// view.
  bool get busy => _busy;

  /// The assistant selected in the two-pane layout.
  DshAssistant? get selectedAssistant => book.selected;

  /// The local environment controller, when this device has one.
  LocalController? get local => _local;

  /// The one optional background-running controller, when this build has one.
  ///
  /// It is a controller of its own rather than part of the local state because
  /// it outlives one deployment: the user's choice is a device preference, and
  /// the screens ask it whether DSH may keep running after the app leaves the
  /// foreground.
  BackgroundRunController? get background => _background;

  /// Whether the app should open an assistant automatically, once; the home
  /// screen consumes it.
  DshAssistant? get autoOpenRequest => _autoOpenRequest;

  /// Reads the stored book, attaches the local environment when there is one,
  /// and arms auto-open. Call once after construction.
  Future<void> init() async {
    try {
      await _library.load();
    } on BookFormatException catch (error) {
      _loadError = error;
    } on Object catch (error) {
      // An unreadable file (permissions, a full disk, a directory in its
      // place) must reach the reset screen like damaged JSON instead of
      // escaping init and leaving the app on a blank frame forever.
      _loadError = BookFormatException(
        'the stored book cannot be read: $error',
      );
    }
    final stored = book.local;
    if (stored != null && _localRuntime != null) {
      await _attachLocal(stored);
      // The attached controller starts out knowing only the stored config.
      // Read the environment before the first frame so the home screen never
      // claims "not deployed" for a working deployment (auto-open used to
      // branch on that lie), then read the versions in the background: that
      // full read may boot the guest, which must not delay the frame.
      await _local?.hydrate();
      // Background running keeps `dsh web` (and its process) alive after
      // Android destroys the engine when the task is swiped away. Adopting the
      // still-answering server here keeps the next launch from starting a
      // second one on a new port and orphaning the first.
      await _local?.adoptSavedServer();
      unawaited(_local?.refresh());
    }
    _themeMode.value = await _loadThemeMode();
    final auto = book.autoOpen;
    if (auto != null) _autoOpenRequest = auto;
    _loading = false;
    _notify();
    _syncBackground();
  }

  /// Consumes the pending auto-open request; the home screen calls this once.
  DshAssistant? takeAutoOpenRequest() {
    final target = _autoOpenRequest;
    _autoOpenRequest = null;
    return target;
  }

  /// Replaces the stored book with an empty one after a reset.
  Future<void> resetBook() async {
    await _library.replaceAll(AssistantBook.empty);
    _loadError = null;
    _addresses.clear();
    _autoOpenRequest = null;
    await _detachLocal();
    _notify();
  }

  /// Reads an address's metadata, e.g. to validate it before saving.
  ///
  /// Throws [TunnelOpenException] when the address is not usable.
  AddressInfo inspect(String address) => _inspector(address);

  /// Parses and probes a direct address for the add form. Throws
  /// [DirectAddressException] when it cannot be read as one.
  Future<DirectProbeResult> probeDirect(String input) =>
      _directProbe(parseDirectAddress(input.trim()));

  /// The cached metadata of [assistant]'s tailcat address, or null when it
  /// cannot be read on this build.
  AddressInfo? addressInfoFor(DshAssistant assistant) {
    final cached = _addresses[assistant.id];
    if (cached != null) return cached;
    final link = assistant.plugin;
    if (link == null) return null;
    try {
      final info = _inspector(link.address);
      _addresses[assistant.id] = info;
      return info;
    } on Object {
      return null;
    }
  }

  /// Adds a plugin assistant with a fresh client key and notifies.
  Future<DshAssistant> addPluginAssistant({
    required String address,
    required String label,
    int tunnelPort = defaultTunnelPort,
    int forwardedPort = defaultForwardedPort,
  }) async {
    final assistant = await _library.addPluginAssistant(
      address: address,
      label: label,
      tunnelPort: tunnelPort,
      forwardedPort: forwardedPort,
    );
    await _library.selectAssistant(assistant.id);
    _notify();
    return assistant;
  }

  /// Adds a direct assistant and notifies.
  Future<DshAssistant> addDirectAssistant({
    required Uri origin,
    required String label,
    String? token,
  }) async {
    final assistant = await _library.addDirectAssistant(
      origin: origin,
      label: label,
      token: token,
    );
    await _library.selectAssistant(assistant.id);
    _notify();
    return assistant;
  }

  /// Creates the one local assistant and its environment record, and attaches
  /// the controller. Returns the existing assistant when there already is one.
  ///
  /// Throws [UnsupportedError] when this build has no local runtime.
  Future<DshAssistant> addLocalAssistant({
    required String label,
    String? distroId,
  }) async {
    final existing = book.localAssistant;
    if (existing != null) return existing;
    final runtime = await _resolveRuntime();
    if (runtime == null) {
      throw UnsupportedError('no local runtime on this build');
    }
    final config = LocalEnvironmentConfig(
      runtime: runtime.kind,
      distroId: distroId ?? runtime.defaultDistroId,
      port: 0,
    );
    final assistant = await _library.addLocalAssistant(
      label: label,
      config: config,
    );
    await _attachLocal(config, runtime: runtime);
    await _library.selectAssistant(assistant.id);
    await _local?.refresh();
    _notify();
    return assistant;
  }

  /// The app-wide appearance choice; follows the system until changed.
  ThemeMode get themeMode => _themeMode.value;

  /// Notifies the app of appearance changes without rebuilding the screens
  /// for every session update.
  ValueListenable<ThemeMode> get appearance => _themeMode;

  /// Changes the appearance and persists the choice.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode.value) return;
    _themeMode.value = mode;
    await _appearanceStore?.write(mode);
  }

  Future<ThemeMode> _loadThemeMode() async {
    try {
      return await _appearanceStore?.read() ?? ThemeMode.system;
    } on Object {
      return ThemeMode.system;
    }
  }

  /// Whether a local deployment record exists.
  bool get hasLocal => book.hasLocal;

  /// Warms the local `dsh web` while the user is looking at the assistant, so
  /// opening its Harness does not wait for a cold startup.
  ///
  /// Errors stay inside the controller: the visible start/connect path reports
  /// them with the same phase and sentences.
  Future<void> prewarmLocal() async {
    await _local?.prewarm();
  }

  /// Re-reads the local environment; the home screen does it when the app
  /// comes back, because the server may have died while it was away.
  Future<void> refreshLocal() async {
    await _local?.refresh();
  }

  /// Installs (or retries installing) the local environment.
  Future<void> installLocal({String? distroId, bool? withOffice}) async {
    final controller = await ensureLocal();
    if (controller == null) return;
    if (controller.distros.isEmpty && !controller.distrosLoaded) {
      await controller.loadDistros();
    }
    await controller.install(distroId: distroId, withOffice: withOffice);
    _notify();
  }

  /// The distributions the local setup screen can offer before any local record
  /// exists (Android discovers Ubuntu releases; desktop and iOS return one).
  /// Cached for the app session; an empty list means none could be read.
  Future<List<LocalDistroOption>> availableLocalDistros() async {
    final cached = _localDistros;
    if (cached != null) return cached;
    final controller = _local;
    if (controller != null) {
      if (!controller.distrosLoaded) await controller.loadDistros();
      final options = controller.distros;
      if (options.isNotEmpty) _localDistros = options;
      return options;
    }
    final runtime = await _resolveRuntime();
    if (runtime == null) return const <LocalDistroOption>[];
    try {
      final options = await runtime.distros();
      _localDistros = options;
      return options;
    } on Object {
      return const <LocalDistroOption>[];
    }
  }

  /// The distribution a fresh deployment should preselect, when known.
  String? get defaultLocalDistroId {
    final options = _localDistros;
    if (options == null || options.isEmpty) return null;
    return options.first.id;
  }

  /// Resolves and attaches the local controller, creating it from the stored
  /// config when needed.
  Future<LocalController?> ensureLocal() async {
    final existing = _local;
    if (existing != null) return existing;
    final config = book.local;
    if (config == null) return null;
    return _attachLocal(config);
  }

  /// Renames [assistant]; empty names are ignored.
  Future<void> renameAssistant(DshAssistant assistant, String label) async {
    final trimmed = label.trim();
    if (trimmed.isEmpty || trimmed == assistant.label) return;
    await _library.updateAssistant(assistant.copyWith(label: trimmed));
    _notify();
  }

  /// Changes the two ports of a plugin [assistant].
  Future<void> updatePorts(
    DshAssistant assistant, {
    required int tunnelPort,
    required int forwardedPort,
  }) async {
    final link = assistant.plugin;
    if (link == null) return;
    await _library.updateAssistant(
      assistant.copyWith(
        plugin: link.copyWith(
          tunnelPort: tunnelPort,
          forwardedPort: forwardedPort,
        ),
      ),
    );
    _notify();
  }

  /// Replaces a direct assistant's stored origin and token.
  Future<void> updateDirect(
    DshAssistant assistant, {
    required Uri origin,
    String? token,
  }) async {
    final link = assistant.direct;
    if (link == null) return;
    await _library.updateAssistant(
      assistant.copyWith(
        direct: DirectLink(
          origin: DirectLink.normalizeOrigin(origin),
          token: token == null || token.trim().isEmpty ? null : token.trim(),
        ),
      ),
    );
    _notify();
  }

  /// Marks [assistant] as the selected one in the two-pane layout.
  Future<void> selectAssistant(DshAssistant? assistant) async {
    await _library.selectAssistant(assistant?.id);
    _notify();
  }

  /// Sets the open-at-launch switch on [assistant] and clears it elsewhere.
  Future<void> setAutoOpen(DshAssistant assistant, {required bool open}) async {
    await _library.setAutoOpen(assistant.id, open: open);
    _notify();
  }

  /// Deletes [assistant], disconnecting first when it is the live one. The
  /// local assistant's environment is left in place until the user asks the
  /// local screen to remove it.
  Future<void> removeAssistant(DshAssistant assistant) async {
    if (_sessionAssistantId == assistant.id ||
        _connectingAssistantId == assistant.id) {
      await disconnect();
    }
    await _library.removeAssistant(assistant.id);
    _addresses.remove(assistant.id);
    if (assistant.kind == AssistantKind.local) {
      await _detachLocal();
    }
    _notify();
  }

  /// Saves the local environment config and hands it to the controller.
  Future<void> saveLocalConfig(LocalEnvironmentConfig config) async {
    await _library.setLocalEnvironment(config);
    await _local?.configure(config);
    _notify();
  }

  /// Starts a session to [assistant], replacing any current one.
  Future<void> connect(DshAssistant assistant) {
    if (_busy) return Future<void>.value();
    final future = _connect(assistant);
    _connectInFlight = future;
    return future.whenComplete(() {
      if (identical(_connectInFlight, future)) _connectInFlight = null;
    });
  }

  Future<void> _connect(DshAssistant assistant) async {
    _busy = true;
    final epoch = ++_connectEpoch;
    _connectingAssistantId = assistant.id;
    try {
      await _stopSession();
      if (epoch != _connectEpoch) return;
      _sessionAssistantId = assistant.id;
      _path = null;
      _relayPing = null;
      _latencyHistory.clear();
      _status = const SessionStatus(phase: SessionPhase.connecting);
      _touchedThisSession = false;
      await _library.selectAssistant(assistant.id);
      if (epoch != _connectEpoch) return;
      SessionDriver? session;
      try {
        session = await _sessionFor(assistant, epoch);
      } on Object catch (error) {
        if (epoch != _connectEpoch) return;
        _setFailure(SessionFailure.unknown, detail: error.toString());
        _notify();
        return;
      }
      if (epoch != _connectEpoch) {
        // Cancelled while the session was being built (a local server may have
        // just been started): close it rather than leak it.
        if (session != null) {
          try {
            await session.stop();
          } on Object {
            // Nothing was left to close.
          }
        }
        return;
      }
      if (session == null) {
        _notify();
        return;
      }
      _session = session;
      _subscriptions
        ..add(session.statuses.listen(_onStatus))
        ..add(session.paths.listen(_onPath))
        ..add(session.relayPings.listen(_onRelayPing));
      _notify();
      await session.start();
    } finally {
      // A cancelled connect no longer owns the busy flag: disconnect() cleared
      // it and may already have started a different connection. Only the
      // epoch that still owns this attempt may reset the shared state.
      if (epoch == _connectEpoch) {
        _connectingAssistantId = null;
        _busy = false;
        _notify();
      }
    }
  }

  /// Stops the live session, if any.
  ///
  /// Also cancels a connect that is still booting: its orchestrator owns
  /// [busy], so the old "busy means ignore" rule made the cancel button a
  /// no-op exactly when it was needed. The epoch check in [connect] makes the
  /// cancelled attempt leave the idle state alone.
  Future<void> disconnect() async {
    final inFlight = _connectInFlight;
    if (inFlight != null) {
      _connectEpoch++;
      final connectingId = _connectingAssistantId;
      await _stopSession();
      // A local connect may be waiting for a 90-second server boot. Stopping
      // that boot is what makes Cancel (and deleting the assistant) prompt;
      // a plugin/direct connect is already released by _stopSession.
      if (connectingId != null &&
          book.byId(connectingId)?.kind == AssistantKind.local) {
        await _local?.cancelStart();
      }
      try {
        await inFlight;
      } on Object {
        // The connect already recorded its own failure, if any.
      }
      _connectingAssistantId = null;
    } else if (_busy) {
      return;
    }
    _busy = true;
    try {
      await _stopSession();
      _sessionAssistantId = null;
      _status = const SessionStatus(phase: SessionPhase.idle);
      _path = null;
      _relayPing = null;
      _latencyHistory.clear();
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Retries the live assistant after a failure.
  Future<void> retry() async {
    final assistant = sessionAssistant;
    if (assistant == null) return;
    await connect(assistant);
  }

  /// Opens the live Harness in the system browser; false when there is none.
  ///
  /// Opens [harnessUri], not [localUri]: a direct or local Harness that needs
  /// its launch token would otherwise answer 401. The system browser exchanges
  /// the token for the same cookie the in-app WebView gets.
  Future<bool> openExternally() async {
    final uri = harnessUri;
    if (uri == null) return false;
    return _openLink(uri);
  }

  bool _cancelled(int epoch) => epoch != _connectEpoch;

  Future<SessionDriver?> _sessionFor(DshAssistant assistant, int epoch) async {
    switch (assistant.kind) {
      case AssistantKind.plugin:
        final link = assistant.plugin;
        if (link == null) {
          _setFailure(SessionFailure.addressRejected);
          return null;
        }
        return _pluginSessions(link);
      case AssistantKind.direct:
        final link = assistant.direct;
        if (link == null) {
          _setFailure(SessionFailure.addressRejected);
          return null;
        }
        return DirectSession(link: link, check: _directProbe);
      case AssistantKind.local:
        final controller = await ensureLocal();
        if (_cancelled(epoch)) return null;
        if (controller == null) {
          _setFailure(SessionFailure.localUnsupported);
          return null;
        }
        if (controller.probe == null || !controller.installed) {
          // An attached controller has only the stored config; ask the runtime
          // once before assuming the environment was never installed.
          await controller.refresh();
          if (_cancelled(epoch)) return null;
        }
        if (controller.phase == LocalPhase.unsupported ||
            controller.probe?.supported == false) {
          // "Unsupported" and "not installed" are different answers; a phone
          // that cannot run PRoot must not be told to install something.
          _setFailure(SessionFailure.localUnsupported);
          return null;
        }
        if (!controller.installed) {
          _setFailure(SessionFailure.localNotInstalled);
          return null;
        }
        // The check must happen immediately before ensureRunning: after this
        // point the boot is owned by the controller, and disconnect() cancels
        // it through cancelStart().
        if (_cancelled(epoch)) return null;
        try {
          final server = await controller.ensureRunning();
          if (_cancelled(epoch)) return null;
          return DirectSession(
            link: DirectLink(origin: server.uri, token: server.launchToken),
            check: _directProbe,
          );
        } on LocalRuntimeException catch (error) {
          if (_cancelled(epoch)) return null;
          _setFailure(
            SessionFailure.localStartFailed,
            detail: [error.code, ?error.detail].join(': '),
          );
          return null;
        }
    }
  }

  Future<LocalEnvironmentRuntime?> _resolveRuntime() async {
    final resolver = _localRuntime;
    if (resolver == null) return null;
    try {
      return await resolver();
    } on Object {
      return null;
    }
  }

  Future<LocalController?> _attachLocal(
    LocalEnvironmentConfig config, {
    LocalEnvironmentRuntime? runtime,
  }) async {
    final resolved = runtime ?? await _resolveRuntime();
    if (resolved == null) return null;
    await _detachLocal();
    // The stored runtime may name another platform (a book copied between
    // devices); this device's runtime wins, and the record follows it.
    final current = config.runtime == resolved.kind
        ? config
        : config.copyWith(runtime: resolved.kind);
    if (!identical(current, config)) {
      await _library.setLocalEnvironment(current);
    }
    final controller = LocalController(
      config: current,
      runtime: resolved,
      fetchText: _fetchText,
      persist: _library.setLocalEnvironment,
      clock: _clock,
      serverRecords: _localServerRecords,
      serverCheck: _localServerCheck,
    )..addListener(_onLocalChanged);
    _local = controller;
    _notify();
    return controller;
  }

  Future<void> _detachLocal() async {
    final controller = _local;
    _local = null;
    if (controller != null) {
      controller
        ..removeListener(_onLocalChanged)
        ..dispose();
    }
    _syncBackground();
  }

  void _onLocalChanged() {
    _notify();
    _syncBackground();
  }

  /// Tells the background keep-alive whether a local server needs the CPU.
  ///
  /// The keep-alive itself is app-wide and does not follow the server; this
  /// answer only adds the partial wake lock while `dsh web` is starting or
  /// running, because the boot and the guest are real CPU work. The controller
  /// notifies for every log line and probe too, so only a change of answer is
  /// forwarded (the controller's own call is idempotent either way).
  void _syncBackground() {
    final background = _background;
    if (background == null) return;
    final phase = _local?.phase;
    final holding = phase == LocalPhase.starting || phase == LocalPhase.running;
    if (holding == _backgroundHeld) return;
    _backgroundHeld = holding;
    unawaited(background.syncLocalServer(running: holding));
  }

  void _setFailure(SessionFailure failure, {String? detail}) {
    _status = SessionStatus(
      phase: SessionPhase.failed,
      failure: failure,
      detail: detail,
    );
    _notify();
  }

  void _onStatus(SessionStatus status) {
    // A cancelled connect can leave one queued event after its listeners were
    // detached; it must not repaint a screen that already went idle.
    if (_session == null) return;
    _status = status;
    if (status.phase == SessionPhase.online && !_touchedThisSession) {
      _touchedThisSession = true;
      final id = _sessionAssistantId;
      if (id != null) unawaited(_library.touchAssistant(id));
    }
    _notify();
  }

  void _onPath(TunnelPath path) {
    if (_session == null) return;
    _path = path;
    _latencyHistory.add(path.latency);
    if (_latencyHistory.length > _historyLimit) _latencyHistory.removeAt(0);
    _notify();
  }

  void _onRelayPing(Duration latency) {
    if (_session == null) return;
    _relayPing = latency;
    _notify();
  }

  Future<void> _stopSession() async {
    final subscriptions = List<StreamSubscription<Object?>>.of(_subscriptions);
    _subscriptions.clear();
    // Detaching listeners is synchronous; the cleanup futures a stream hands
    // back are not load-bearing once the session itself is stopped below, so
    // they must not hold the next session up.
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    final session = _session;
    _session = null;
    if (session != null) {
      try {
        await session.stop();
      } on Object {
        // The session may already be gone; nothing is left to close.
      }
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_stopSession());
    unawaited(_detachLocal());
    _themeMode.dispose();
    super.dispose();
  }
}
