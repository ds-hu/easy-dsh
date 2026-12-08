// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh/src/local/local_controller.dart';
import 'package:easy_dsh/src/local/network.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/local/server_record.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/local_runtime.dart';
import '../support/local_server_record.dart';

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

  group('localHarnessAnswers', () {
    test('accepts the tokenless refusal of a live server', () async {
      final (server, served) = await _answerOnce(
        HttpStatus.unauthorized,
        'dsh web authentication required',
      );

      expect(await localHarnessAnswers(server.port), isTrue);
      await served;
    });

    test('rejects a success page', () async {
      final (server, served) = await _answerOnce(
        HttpStatus.ok,
        'the Harness is up',
      );

      expect(await localHarnessAnswers(server.port), isFalse);
      await served;
    });

    test('rejects a 401 that does not name the Harness', () async {
      final (server, served) = await _answerOnce(
        HttpStatus.unauthorized,
        'unauthorized',
      );

      expect(await localHarnessAnswers(server.port), isFalse);
      await served;
    });

    test('rejects a port nobody listens on', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close(force: true);

      expect(await localHarnessAnswers(port), isFalse);
    });
  });

  group('LocalController start', () {
    test('shares one runtime start between concurrent callers', () async {
      final runtime = _installedRuntime();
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
      final runtime = _installedRuntime();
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

  group('LocalController lifecycle races', () {
    test(
      'stop waits for an in-flight start instead of resurrecting it',
      () async {
        final runtime = _installedRuntime();
        final controller = _controller(runtime);
        addTearDown(controller.dispose);
        await controller.hydrate();

        final starting = controller.start();
        await _settle();
        final stopping = controller.stop();
        runtime.finishStart();
        await starting;
        await stopping;

        expect(controller.phase, LocalPhase.ready);
        expect(controller.server, isNull);
        expect(runtime.stopCalls, 1);
      },
    );

    test('install waits for an in-flight start before replacing it', () async {
      final runtime = _installedRuntime()..installEnabled = true;
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();

      final starting = controller.start();
      await _settle();
      final installing = controller.install();
      await _settle();
      // The install must not race the boot on one rootfs.
      expect(runtime.installCalls, 0);

      runtime.finishStart();
      await starting;
      await installing;

      expect(runtime.installCalls, 1);
      expect(controller.phase, LocalPhase.ready);
      expect(controller.installed, isTrue);
    });

    test('install passes withOffice and records it in config', () async {
      final runtime = _installedRuntime()..installEnabled = true;
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();

      await controller.install(withOffice: true);

      expect(runtime.installCalls, 1);
      expect(runtime.lastInstallWithOffice, isTrue);
      expect(controller.config.withOffice, isTrue);
      expect(controller.phase, LocalPhase.ready);
    });

    test(
      'installOffice invokes runtime.installOffice and updates config',
      () async {
        final runtime = _installedRuntime()..installOfficeEnabled = true;
        final controller = _controller(runtime);
        addTearDown(controller.dispose);
        await controller.hydrate();

        expect(controller.config.withOffice, isFalse);
        await controller.installOffice();

        expect(runtime.installOfficeCalls, 1);
        expect(controller.config.withOffice, isTrue);
      },
    );

    test('a configuration change waits for a boot and restarts it', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();

      final starting = controller.start();
      await _settle();
      final configuring = controller.configure(
        controller.config.copyWith(
          env: const [EnvVar(name: 'EASY_DSH_TEST', value: '1')],
        ),
      );
      await _settle();
      // The old boot must finish before its replacement starts.
      expect(runtime.startCalls, 1);
      expect(runtime.stopCalls, 0);

      runtime.finishStart();
      await starting;
      await _settle();
      await _settle();
      expect(runtime.startCalls, 2);

      runtime.finishStart();
      await configuring;
      expect(controller.phase, LocalPhase.running);
      expect(runtime.stopCalls, 1);
    });

    test('removal waits for a boot before deleting the rootfs', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();

      final starting = controller.start();
      await _settle();
      final removing = controller.removeDeployment();
      await _settle();
      expect(runtime.removeCalls, 0);

      runtime.finishStart();
      await starting;
      await removing;

      expect(runtime.removeCalls, 1);
      expect(controller.phase, LocalPhase.notInstalled);
      expect(controller.installed, isFalse);
    });

    test('a failed start keeps the deployment installed', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();
      expect(controller.installed, isTrue);

      final starting = controller.start();
      await _settle();
      runtime.failStart(
        const LocalRuntimeException('dsh_exited', 'the server exited'),
      );
      await expectLater(starting, throwsA(isA<LocalRuntimeException>()));

      expect(controller.phase, LocalPhase.failed);
      // The rootfs is still there: the UI offers Start again, not a reinstall.
      expect(controller.installed, isTrue);
    });
  });

  group('LocalController discovery', () {
    test(
      'a distro failure does not turn a running deployment failed',
      () async {
        final runtime = _installedRuntime()
          ..distrosError = const LocalRuntimeException(
            'distro_list_failed',
            'the release list did not answer',
          );
        final controller = _controller(runtime);
        addTearDown(controller.dispose);
        await controller.hydrate();
        expect(controller.phase, LocalPhase.ready);

        await controller.loadDistros();

        expect(controller.phase, LocalPhase.ready);
        expect(controller.errorCode, 'distro_list_failed');
      },
    );

    test('a later discovery clears only the discovery error', () async {
      final runtime = _installedRuntime()
        ..distrosError = const LocalRuntimeException(
          'distro_list_failed',
          'offline',
        );
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();
      await controller.loadDistros();
      expect(controller.errorCode, 'distro_list_failed');

      runtime.distrosError = null;
      await controller.loadDistros();

      expect(controller.errorCode, isNull);
      expect(controller.phase, LocalPhase.ready);
    });
  });

  group('LocalController adopted server', () {
    test('stops the recorded process when the handle is adopted', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 3080, pid: 4242),
      );
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async => true,
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      await controller.adoptSavedServer();
      expect(controller.server?.adopted, isTrue);
      expect(controller.server?.pid, 4242);

      await controller.stop();

      expect(runtime.stoppedAdoptedPids, [4242]);
      expect(controller.phase, LocalPhase.ready);
      expect(store.record, isNull);
    });
  });

  group('LocalController configuration', () {
    test('an environment change restarts a running server', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();
      final starting = controller.start();
      await _settle();
      runtime.finishStart();
      await starting;
      expect(controller.phase, LocalPhase.running);

      final configuring = controller.configure(
        controller.config.copyWith(
          env: const [EnvVar(name: 'DSH_HOST', value: '127.0.0.1')],
        ),
      );
      await _settle();
      runtime.finishStart();
      await configuring;

      expect(runtime.stopCalls, 1);
      expect(runtime.startCalls, 2);
      expect(controller.phase, LocalPhase.running);
      expect(controller.config.env.single.name, 'DSH_HOST');
    });
  });

  group('LocalController start stages', () {
    test('reports preparing, then booting, then clears on success', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      final stages = <LocalStartStage?>[];
      controller.addListener(() => stages.add(controller.startStage));

      final starting = controller.start();
      await _settle();
      expect(controller.phase, LocalPhase.starting);
      // The fake reports booting as soon as its server is launched, exactly
      // where the real runtimes report it after Process.start.
      expect(controller.startStage, LocalStartStage.booting);
      expect(controller.startDetail, isNull);

      runtime.emitLog('dsh web listening on 127.0.0.1:3080');
      expect(controller.startDetail, 'dsh web listening on 127.0.0.1:3080');

      runtime.finishStart();
      await starting;

      expect(controller.phase, LocalPhase.running);
      expect(controller.startStage, isNull);
      expect(controller.startDetail, isNull);
      expect(stages.first, LocalStartStage.preparing);
      expect(
        stages.indexOf(LocalStartStage.preparing),
        lessThan(stages.indexOf(LocalStartStage.booting)),
      );
      expect(stages.last, isNull);
    });

    test('clears the stage when the start fails', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();
      expect(controller.startStage, LocalStartStage.booting);

      runtime.failStart(
        const LocalRuntimeException('dsh_start_timeout', 'no URL was printed'),
      );
      await expectLater(
        starting,
        throwsA(
          isA<LocalRuntimeException>().having(
            (error) => error.code,
            'code',
            'dsh_start_timeout',
          ),
        ),
      );

      expect(controller.phase, LocalPhase.failed);
      expect(controller.startStage, isNull);
      expect(controller.startDetail, isNull);
    });
  });

  group('LocalController hydrate', () {
    test('reads an installed environment without touching versions', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      await controller.hydrate();

      expect(controller.probe?.rootfsReady, isTrue);
      expect(controller.phase, LocalPhase.ready);
      expect(controller.installed, isTrue);
      expect(controller.hydrated, isTrue);
      expect(runtime.probeCalls, 1);
      // versions() is the guest work hydrate exists to avoid at startup.
      expect(runtime.versionsCalls, 0);
    });

    test('reports a missing environment', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true);
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      await controller.hydrate();

      expect(controller.phase, LocalPhase.notInstalled);
      expect(controller.installed, isFalse);
      expect(runtime.versionsCalls, 0);
    });

    test('reports an unsupported device', () async {
      final runtime = _FakeRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      await controller.hydrate();

      expect(controller.phase, LocalPhase.unsupported);
      expect(runtime.versionsCalls, 0);
    });

    test('does not flip the phase while a start is in flight', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();
      expect(controller.phase, LocalPhase.starting);

      await controller.hydrate();

      // The start owns the phase; a readiness read must not roll it back to
      // ready while `dsh web` is booting.
      expect(runtime.probeCalls, 0);
      expect(controller.phase, LocalPhase.starting);
      expect(controller.hydrated, isFalse);

      runtime.finishStart();
      await starting;
      expect(controller.phase, LocalPhase.running);
    });
  });

  group('LocalController server exit', () {
    test('a server that stops on its own fails the phase', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await _running(controller, runtime);

      runtime.reportServerExit(137);

      expect(controller.phase, LocalPhase.failed);
      expect(controller.errorCode, 'dsh_exited');
      expect(controller.errorDetail, 'dsh web exited with code 137');
      expect(controller.server, isNull);
      expect(controller.running, isFalse);
      expect(controller.logs.last, contains('dsh web exited with code 137'));
    });

    test('an exit before the URL is still a start timeout', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();

      runtime.reportServerExit(1);
      expect(controller.phase, LocalPhase.starting);

      runtime.failStart(
        const LocalRuntimeException(
          'dsh_start_timeout',
          'dsh web exited with code 1 before printing its URL',
        ),
      );
      await expectLater(
        starting,
        throwsA(
          isA<LocalRuntimeException>().having(
            (error) => error.code,
            'code',
            'dsh_start_timeout',
          ),
        ),
      );

      expect(controller.phase, LocalPhase.failed);
      expect(controller.errorCode, 'dsh_start_timeout');
      expect(controller.server, isNull);

      // The remembered exit from the failed start must not poison the next one.
      final retry = controller.start();
      await _settle();
      runtime.finishStart();
      await retry;
      expect(controller.phase, LocalPhase.running);
    });

    test(
      'an exit after the URL but before the start returns is not running',
      () async {
        final runtime = _installedRuntime()
          ..exitOnReturn = true
          ..exitCodeOnReturn = 3;
        final controller = _controller(runtime);
        addTearDown(controller.dispose);

        final starting = controller.start();
        await _settle();
        runtime.finishStart();

        await expectLater(
          starting,
          throwsA(
            isA<LocalRuntimeException>().having(
              (error) => error.code,
              'code',
              'dsh_exited',
            ),
          ),
        );
        expect(controller.phase, LocalPhase.failed);
        expect(controller.errorCode, 'dsh_exited');
        expect(controller.errorDetail, 'dsh web exited with code 3');
        expect(controller.server, isNull);
        expect(controller.running, isFalse);
      },
    );

    test('stop does not report the server as a crash', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await _running(controller, runtime);

      await controller.stop();

      expect(controller.phase, LocalPhase.ready);
      expect(controller.errorCode, isNull);
      expect(controller.errorDetail, isNull);
      expect(controller.server, isNull);
      expect(runtime.stopCalls, 1);
    });
  });

  group('LocalController prewarm', () {
    test('refreshes, then starts the server silently', () async {
      final runtime = _installedRuntime();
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
        final runtime = _installedRuntime();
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

    test(
      'waits for the launch version read instead of dropping the warm',
      () async {
        final runtime = _installedRuntime();
        final gate = Completer<void>();
        runtime.versionsGate = gate;
        final controller = _controller(runtime);
        addTearDown(controller.dispose);
        await controller.hydrate();

        // The launch path reads the versions in the background; the home
        // screen's warm request arrives while that read is still running.
        final refreshing = controller.refresh();
        final warming = controller.prewarm();
        await _settle();
        expect(runtime.startCalls, 0);

        gate.complete();
        await refreshing;
        await _settle();
        expect(runtime.startCalls, 1);
        expect(controller.phase, LocalPhase.starting);

        runtime.finishStart();
        await warming;
        expect(controller.phase, LocalPhase.running);
      },
    );

    test('is a no-op once the server is running', () async {
      final runtime = _installedRuntime();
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

  group('LocalController adoption', () {
    test('adopts the saved server when its port answers', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final checked = <int>[];
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (port) async {
          checked.add(port);
          return true;
        },
      );
      addTearDown(controller.dispose);
      // What the app does before the first frame: read the environment, then
      // adopt a server that background running kept alive.
      await controller.hydrate();
      expect(controller.phase, LocalPhase.ready);

      await controller.adoptSavedServer();

      expect(checked, <int>[4567]);
      expect(controller.phase, LocalPhase.running);
      expect(controller.server?.port, 4567);
      expect(controller.serverUri, Uri.parse('http://127.0.0.1:4567'));
      // The browser opens the plain origin; only a real launch URL has a token.
      expect(controller.server?.launchToken, isNull);
      expect(controller.errorCode, isNull);
      expect(runtime.startCalls, 0);
      // Still saved: if this engine dies too, the next launch adopts it again.
      expect(store.record?.port, 4567);
      expect(store.writes, isEmpty);
    });

    test(
      'probes the environment when the launch is not hydrated yet',
      () async {
        final runtime = _installedRuntime();
        final store = MemoryLocalServerRecordStore(
          record: const LocalServerRecord(port: 4567),
        );
        final controller = _adoptingController(
          runtime,
          serverRecords: store,
          serverCheck: (_) async => true,
        );
        addTearDown(controller.dispose);
        expect(controller.phase, LocalPhase.notInstalled);

        await controller.adoptSavedServer();

        expect(runtime.probeCalls, 1);
        expect(runtime.startCalls, 0);
        expect(controller.phase, LocalPhase.running);
        expect(controller.server?.port, 4567);
      },
    );

    test('clears a record whose environment is gone', () async {
      final runtime = _FakeRuntime()
        ..probeResult = const LocalProbe(supported: true);
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);

      await controller.adoptSavedServer();

      expect(controller.phase, LocalPhase.notInstalled);
      expect(controller.server, isNull);
      expect(store.record, isNull);
      expect(
        checks,
        0,
        reason: 'a port cannot belong to a server whose environment is gone',
      );
    });

    test('clears a record whose port no longer answers', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async => false,
      );
      addTearDown(controller.dispose);
      await controller.hydrate();
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.adoptSavedServer();

      expect(controller.phase, LocalPhase.ready);
      expect(controller.server, isNull);
      expect(store.record, isNull);
      expect(notifications, 0, reason: 'a stale record changes no state');
    });

    test('does nothing without a saved record', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore();
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      await controller.adoptSavedServer();

      expect(checks, 0);
      expect(controller.phase, LocalPhase.ready);
      expect(store.writes, isEmpty);
    });

    test('does nothing without a record store', () async {
      final runtime = _installedRuntime();
      final controller = _controller(runtime);
      addTearDown(controller.dispose);
      await controller.hydrate();

      await controller.adoptSavedServer();

      expect(controller.phase, LocalPhase.ready);
      expect(controller.server, isNull);
    });

    test('does nothing while a probe action is in flight', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);

      // refresh() owns the phase (it sets busy synchronously); adoption must
      // not read the record under it.
      final refreshing = controller.refresh();
      await controller.adoptSavedServer();
      await refreshing;

      expect(checks, 0);
      expect(controller.server, isNull);
      expect(store.record?.port, 4567);
    });

    test('does nothing while a start is in flight', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      final starting = controller.start();
      await _settle();
      expect(controller.phase, LocalPhase.starting);

      await controller.adoptSavedServer();
      expect(checks, 0, reason: 'a start owns the server');

      runtime.finishStart();
      await starting;
      await _settle();
      expect(controller.server?.port, 3080);
      expect(
        store.record?.port,
        3080,
        reason: 'the successful start saved its own port',
      );
      expect(store.writes, hasLength(1));
    });

    test('a start that begins during the port check wins', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final check = Completer<bool>();
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) => check.future,
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      final adopting = controller.adoptSavedServer();
      await _settle();
      expect(controller.phase, LocalPhase.ready);

      final starting = controller.start();
      await _settle();
      check.complete(true);
      await adopting;

      // The check answered for the saved port, but the start began first and
      // owns the server now; adopting would replace its handle.
      expect(controller.phase, LocalPhase.starting);
      expect(controller.server, isNull);

      runtime.finishStart();
      await starting;
      await _settle();
      expect(controller.server?.port, 3080);
    });

    test('ensureRunning reuses the adopted server', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async => true,
      );
      addTearDown(controller.dispose);
      await controller.hydrate();
      await controller.adoptSavedServer();

      final server = await controller.ensureRunning();

      expect(server.port, 4567);
      expect(runtime.startCalls, 0);
    });

    test('a start saves the running port', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore();
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();
      runtime.finishStart();
      await starting;
      await _settle();

      expect(store.record?.port, 3080);
    });

    test('a failed start clears the saved record', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();
      runtime.failStart(
        const LocalRuntimeException('dsh_start_timeout', 'no URL was printed'),
      );
      await expectLater(starting, throwsA(isA<LocalRuntimeException>()));

      expect(store.record, isNull);
      expect(controller.phase, LocalPhase.failed);
    });

    test('stop clears the saved record', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore();
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);
      await _running(controller, runtime);
      await _settle();
      expect(store.record?.port, 3080);

      await controller.stop();

      expect(store.record, isNull);
      expect(controller.running, isFalse);
    });

    test('removeDeployment clears the saved record', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore();
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);
      await _running(controller, runtime);
      await _settle();
      expect(store.record?.port, 3080);

      await controller.removeDeployment();

      expect(store.record, isNull);
      expect(controller.phase, LocalPhase.notInstalled);
    });

    test('a spontaneous exit clears the saved record', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore();
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);
      await _running(controller, runtime);
      await _settle();

      runtime.reportServerExit(137);
      await _settle();

      expect(controller.errorCode, 'dsh_exited');
      expect(store.record, isNull);
    });

    test('dispose leaves the record for the next engine', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async => true,
      );
      await controller.hydrate();
      await controller.adoptSavedServer();
      expect(controller.phase, LocalPhase.running);

      controller.dispose();
      await _settle();

      // The whole point: background running keeps the process alive after the
      // engine is gone, so the record must survive dispose.
      expect(store.record?.port, 4567);
      expect(store.writes, isEmpty);
    });

    test('a port check that throws clears the record instead', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      );
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async => throw StateError('connection reset'),
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      // Must not throw: a stale record cannot fail a launch.
      await controller.adoptSavedServer();

      expect(controller.server, isNull);
      expect(store.record, isNull);
    });

    test('a store that cannot read is a quiet no-op', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 4567),
      )..readError = StateError('disk unavailable');
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      // Persistence is best effort; a broken store must not fail the launch.
      await controller.adoptSavedServer();

      expect(checks, 0);
      expect(controller.phase, LocalPhase.ready);
      expect(controller.server, isNull);
    });

    test('a store that cannot write does not fail a start', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore()
        ..writeError = StateError('disk full');
      final controller = _adoptingController(runtime, serverRecords: store);
      addTearDown(controller.dispose);

      final starting = controller.start();
      await _settle();
      runtime.finishStart();
      await starting;
      await _settle();

      expect(controller.phase, LocalPhase.running);
      expect(controller.server?.port, 3080);
      expect(store.record, isNull);
    });

    test('clears a record with an impossible port', () async {
      final runtime = _installedRuntime();
      final store = MemoryLocalServerRecordStore(
        record: const LocalServerRecord(port: 0),
      );
      var checks = 0;
      final controller = _adoptingController(
        runtime,
        serverRecords: store,
        serverCheck: (_) async {
          checks++;
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.hydrate();

      // A store is an external boundary; one bad record must not throw.
      await controller.adoptSavedServer();

      expect(checks, 0);
      expect(controller.server, isNull);
      expect(store.record, isNull);
    });
  });
}

/// A runtime whose probe reports a ready environment.
_FakeRuntime _installedRuntime() =>
    _FakeRuntime()
      ..probeResult = const LocalProbe(supported: true, rootfsReady: true);

LocalController _controller(_FakeRuntime runtime) => LocalController(
  config: LocalEnvironmentConfig.defaults(),
  runtime: runtime,
  persist: (_) async {},
  fetchText: (_) async => '{"dist-tags": {"latest": "9.9.9"}}',
);

/// A controller that persists its running port in [serverRecords] and asks
/// [serverCheck] whether a saved one still answers (false unless a test says
/// otherwise).
LocalController _adoptingController(
  _FakeRuntime runtime, {
  required MemoryLocalServerRecordStore serverRecords,
  LocalServerCheck? serverCheck,
}) => LocalController(
  config: LocalEnvironmentConfig.defaults(),
  runtime: runtime,
  persist: (_) async {},
  fetchText: (_) async => '{"dist-tags": {"latest": "9.9.9"}}',
  serverRecords: serverRecords,
  serverCheck: serverCheck ?? (_) async => false,
);

/// Serves exactly one request with [status] and [body] on loopback.
Future<(HttpServer, Future<void>)> _answerOnce(int status, String body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final served = server.first.then((request) async {
    request.response.statusCode = status;
    request.response.write(body);
    await request.response.close();
  });
  return (server, served);
}

/// Starts [controller] and leaves it with a running server.
Future<void> _running(LocalController controller, _FakeRuntime runtime) async {
  final starting = controller.start();
  await _settle();
  runtime.finishStart();
  await starting;
  expect(controller.phase, LocalPhase.running);
}

/// Lets queued microtasks and the fake runtime's futures run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

typedef _FakeRuntime = FakeLocalRuntime;
