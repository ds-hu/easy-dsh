// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh/src/local/local_controller.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('localStartPort', () {
    test('uses a configured port as-is', () async {
      expect(await localStartPort(4321), 4321);
    });

    test('picks a bindable loopback port when automatic', () async {
      final port = await localStartPort(0);
      expect(port, greaterThan(0));
      expect(await localPortIsFree(port), isTrue);
    });

    test('reports a bound port as taken', () async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(socket.close);
      expect(await localPortIsFree(socket.port), isFalse);
    });
  });

  group('LocalController start', () {
    test('shares one runtime start between concurrent callers', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final first = controller.start();
      final second = controller.start();
      await _settle();
      runtime.finishStart();

      final a = await first;
      final b = await second;
      expect(runtime.startCalls, 1);
      expect(a.port, 3080);
      expect(b.port, 3080);
      expect(controller.phase, LocalPhase.running);
      expect(controller.server?.port, 3080);
    });

    test('reuses a running server instead of starting twice', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final first = controller.start();
      await _settle();
      runtime.finishStart();
      await first;

      final again = await controller.start();
      expect(runtime.startCalls, 1);
      expect(again.port, 3080);
    });
  });

  group('LocalController prewarm', () {
    test('refreshes, then starts the server silently', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final warming = controller.prewarm();
      await _settle();
      expect(runtime.probeCalls, 1);
      expect(runtime.startCalls, 1);
      expect(controller.phase, LocalPhase.starting);

      runtime.finishStart();
      await warming;
      expect(controller.phase, LocalPhase.running);
    });

    test(
      'a refresh during prewarm does not step on the starting phase',
      () async {
        final runtime = _FakeRuntime()
          ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
        final controller = _controller(runtime);
        addTearDown(controller.dispose);

        final warming = controller.prewarm();
        await _settle();
        expect(controller.phase, LocalPhase.starting);

        await controller.refresh();
        expect(controller.phase, LocalPhase.starting);
        expect(controller.installed, isTrue);

        runtime.finishStart();
        await warming;
        expect(controller.phase, LocalPhase.running);
      },
    );

    test('is a no-op once the server is running', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true, rootfsReady: true);
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final first = controller.start();
      await _settle();
      runtime.finishStart();
      await first;

      await controller.prewarm();
      expect(runtime.startCalls, 1);
      expect(runtime.probeCalls, 0);
    });
  });
}

LocalController _controller(_FakeRuntime runtime) => LocalController(
  config: LocalEnvironmentConfig.defaults(),
  runtime: runtime,
  persist: (_) async {},
  fetchText: (_) async => '{"dist-tags": {"latest": "9.9.9"}}',
);

/// Lets queued microtasks and the fake runtime's futures run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

final class _FakeRuntime implements LocalEnvironmentRuntime {
  LocalProbe probeResult = const LocalProbe(supported: false);
  Completer<void>? _startGate;
  int probeCalls = 0;
  int startCalls = 0;

  void finishStart() {
    _startGate?.complete();
    _startGate = null;
  }

  @override
  LocalRuntimeKind get kind => LocalRuntimeKind.host;

  @override
  String get platformLabel => 'Test';

  @override
  String get defaultDistroId => 'host';

  @override
  Future<List<LocalDistroOption>> distros() async => const [
    LocalDistroOption(id: 'host', label: 'Test', detail: 'host'),
  ];

  @override
  Future<LocalProbe> probe() async {
    probeCalls++;
    return probeResult;
  }

  @override
  Future<void> install({
    required String distroId,
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> updateDsh({
    required void Function(LocalDeployEvent event) onEvent,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<LocalServer> start({
    required int port,
    required Map<String, String> environment,
    required void Function(String line) onLog,
  }) async {
    startCalls++;
    final bound = port == 0 ? 3080 : port;
    final gate = _startGate = Completer<void>();
    await gate.future;
    return LocalServer(port: bound, uri: Uri.parse('http://127.0.0.1:$bound'));
  }

  @override
  Future<void> stop() async {}

  @override
  Future<LocalVersions> versions() async => const LocalVersions();

  @override
  Future<LocalFileSystem> files() async => throw UnimplementedError();

  @override
  Future<void> remove() async {}

  @override
  Future<void> dispose() async {}
}
