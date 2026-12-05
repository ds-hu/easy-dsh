// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh/src/background/background_run.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/background.dart';

void main() {
  /// A controller wired to fakes, with [init] already run unless asked not to.
  BackgroundRunController testController(
    FakeBackgroundRunPlatform platform,
    MemoryBackgroundRunStore store,
  ) {
    final controller = BackgroundRunController(
      platform: platform,
      store: store,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  /// The same, initialized as the app shell does it: [init], then the first
  /// localized notification text. The text is what lets a saved opt-in start
  /// the app-wide keep-alive, so the queue is drained before returning.
  Future<BackgroundRunController> initialized(
    FakeBackgroundRunPlatform platform,
    MemoryBackgroundRunStore store,
  ) async {
    final controller = testController(platform, store);
    await controller.init();
    controller.setNotificationTexts(title: 'Test', body: 'Test app');
    await pumpEventQueue();
    return controller;
  }

  group('init', () {
    test(
      'reads the stored opt-in and starts the app-wide keep-alive',
      () async {
        final platform = FakeBackgroundRunPlatform(
          statusValue: backgroundStatus(
            notificationsGranted: false,
            batteryUnrestricted: false,
          ),
        );
        final store = MemoryBackgroundRunStore(enabled: true);
        final controller = await initialized(platform, store);

        expect(controller.supported, isTrue);
        expect(controller.enabled, isTrue);
        // The opt-in belongs to the app: no local server was told to run, and
        // none is needed for the keep-alive.
        expect(controller.active, isTrue);
        expect(controller.busy, isFalse);
        expect(controller.notificationsGranted, isFalse);
        expect(controller.batteryUnrestricted, isFalse);
        expect(controller.errorCode, isNull);
        expect(platform.activations.single.title, 'Test');
        expect(platform.activations.single.body, 'Test app');
        expect(platform.activations.single.holdCpu, isFalse);
      },
    );

    test('a damaged preference is off, not an error', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true)..readError = true;
      final controller = await initialized(platform, store);

      expect(controller.enabled, isFalse);
      expect(controller.active, isFalse);
      expect(controller.errorCode, isNull);
      expect(platform.activations, isEmpty);
    });

    test('a changing permission stops a running keep-alive', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      expect(controller.active, isTrue);

      // The user revoked the required permission in system settings.
      platform.statusValue = backgroundStatus(authorized: false);
      await controller.init();

      expect(controller.active, isFalse);
      expect(platform.deactivations, 1);
    });
  });

  group('notification text', () {
    test('a saved opt-in waits for the first localized text', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = testController(platform, store);
      await controller.init();

      // Adopting a saved opt-in runs before the first frame, when the locale
      // (and therefore the notification text) is not available yet. No local
      // server is involved either way.
      expect(controller.active, isFalse);

      controller.setNotificationTexts(
        title: 'Travel DSH',
        body: 'Tap to return.',
      );
      await pumpEventQueue();

      expect(controller.active, isTrue);
      expect(platform.activations.single.title, 'Travel DSH');
      expect(platform.activations.single.body, 'Tap to return.');
    });
  });

  group('enable', () {
    test(
      'persists and activates the whole app, with no server running',
      () async {
        final platform = FakeBackgroundRunPlatform();
        final store = MemoryBackgroundRunStore();
        final controller = await initialized(platform, store);
        expect(platform.activations, isEmpty);

        await controller.enable(
          notificationTitle: 'Easy DSH is running in the background',
          notificationBody: 'Tap to return to Easy DSH.',
        );

        expect(store.enabled, isTrue);
        expect(store.writes, [true]);
        expect(controller.enabled, isTrue);
        expect(controller.active, isTrue);
        expect(controller.errorCode, isNull);
        expect(
          platform.activations.single.title,
          'Easy DSH is running in the background',
        );
        expect(platform.activations.single.body, 'Tap to return to Easy DSH.');
        expect(platform.activations.single.holdCpu, isFalse);
      },
    );

    test('asks for notifications before the battery exemption', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);
      platform.calls.clear();

      await controller.enable(notificationTitle: 't', notificationBody: 'b');

      expect(platform.calls.first, 'requestNotifications');
      expect(platform.calls[1], 'requestBatteryExemption');
    });

    test('a denied notification permission does not fail or hold back '
        'the keep-alive', () async {
      final platform = FakeBackgroundRunPlatform(
        statusValue: backgroundStatus(notificationsGranted: false),
      );
      platform.notificationsAnswer = false;
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);

      await controller.enable(notificationTitle: 't', notificationBody: 'b');

      expect(controller.enabled, isTrue);
      expect(controller.active, isTrue);
      expect(controller.notificationsGranted, isFalse);
      expect(controller.errorCode, isNull);
      expect(platform.activations, hasLength(1));
    });

    test('is a no-op on an unsupported platform', () async {
      final platform = FakeBackgroundRunPlatform(
        statusValue: backgroundStatus(
          supported: false,
          authorized: false,
          notificationsGranted: false,
          batteryUnrestricted: false,
        ),
      );
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);
      platform.calls.clear();

      await controller.enable(notificationTitle: 't', notificationBody: 'b');

      expect(controller.enabled, isFalse);
      expect(store.writes, isEmpty);
      expect(platform.activations, isEmpty);
      expect(platform.calls, isEmpty);
    });

    test('is idempotent while the opt-in is already on', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      platform.calls.clear();

      await controller.enable(notificationTitle: 't', notificationBody: 'b');

      expect(platform.calls, isEmpty);
      expect(store.writes, isEmpty);
    });

    test(
      'a refused activation keeps the opt-in and records the error',
      () async {
        final platform = FakeBackgroundRunPlatform();
        platform.activateError = StateError('foreground service refused');
        final store = MemoryBackgroundRunStore();
        final controller = await initialized(platform, store);

        await controller.enable(notificationTitle: 't', notificationBody: 'b');

        expect(controller.enabled, isTrue);
        expect(controller.active, isFalse);
        expect(controller.errorCode, 'background_failed');
        expect(store.enabled, isTrue);
      },
    );

    test(
      'a failed permission request keeps the opt-in off and reports it',
      () async {
        final platform = FakeBackgroundRunPlatform();
        platform.requestError = StateError('no activity');
        final store = MemoryBackgroundRunStore();
        final controller = await initialized(platform, store);

        await controller.enable(notificationTitle: 't', notificationBody: 'b');

        expect(controller.enabled, isFalse);
        expect(controller.errorCode, 'background_failed');
        expect(store.writes, isEmpty);
      },
    );
  });

  group('syncLocalServer', () {
    test(
      'only changes the CPU hint; it never starts or stops the keep-alive',
      () async {
        final platform = FakeBackgroundRunPlatform();
        final store = MemoryBackgroundRunStore(enabled: true);
        final controller = await initialized(platform, store);
        expect(controller.active, isTrue);
        expect(platform.activations, hasLength(1));
        platform.calls.clear();

        await controller.syncLocalServer(running: true);
        expect(controller.active, isTrue);
        expect(platform.activations, hasLength(2));
        expect(platform.activations.last.holdCpu, isTrue);

        await controller.syncLocalServer(running: true);
        expect(platform.activations, hasLength(2));

        await controller.syncLocalServer(running: false);
        expect(controller.active, isTrue);
        expect(platform.activations, hasLength(3));
        expect(platform.activations.last.holdCpu, isFalse);
        expect(platform.deactivations, 0);
      },
    );

    test('does nothing while the opt-in is off', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);
      platform.calls.clear();

      await controller.syncLocalServer(running: true);

      expect(controller.active, isFalse);
      expect(platform.calls, isEmpty);
    });

    test('a server starting during an activation is not lost', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = testController(platform, store);
      await controller.init();
      final gate = platform.activateGate = Completer<void>();

      controller.setNotificationTexts(title: 'Test', body: 'Test app');
      await pumpEventQueue();
      expect(platform.activations.single.holdCpu, isFalse);

      // The local server starts while the first activation is still in
      // flight. Its hint must reach the platform once that call returns, and
      // the controller must not mistake the in-flight call for an update.
      final sync = controller.syncLocalServer(running: true);
      gate.complete();
      await sync;
      await pumpEventQueue();

      expect(platform.activations.map((call) => call.holdCpu), [false, true]);
      expect(controller.active, isTrue);
      expect(controller.errorCode, isNull);
    });

    test('a refused CPU hint stays active and records the error', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      platform.activateError = StateError('foreground service refused');

      await controller.syncLocalServer(running: true);

      expect(controller.active, isTrue);
      expect(controller.errorCode, 'background_failed');
      expect(platform.deactivations, 0);

      platform.activateError = null;
      await controller.syncLocalServer(running: true);

      expect(controller.errorCode, isNull);
      expect(platform.activations.last.holdCpu, isTrue);
    });
  });

  group('grantMissingPermission', () {
    test('re-asks only the missing permissions and applies them', () async {
      final platform = FakeBackgroundRunPlatform(
        statusValue: backgroundStatus(
          notificationsGranted: false,
          batteryUnrestricted: false,
        ),
      );
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      expect(platform.notificationRequests, 0);

      await controller.grantMissingPermission();

      expect(platform.notificationRequests, 1);
      expect(platform.batteryRequests, 1);
      expect(controller.notificationsGranted, isTrue);
      expect(controller.batteryUnrestricted, isTrue);
      expect(controller.active, isTrue);
      expect(controller.errorCode, isNull);
    });

    test('does nothing while the opt-in is off', () async {
      final platform = FakeBackgroundRunPlatform(
        statusValue: backgroundStatus(
          notificationsGranted: false,
          batteryUnrestricted: false,
        ),
      );
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);

      await controller.grantMissingPermission();

      expect(platform.notificationRequests, 0);
      expect(platform.batteryRequests, 0);
    });
  });

  group('setNotificationTexts', () {
    test('the first text starts the app-wide keep-alive', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = testController(platform, store);
      await controller.init();
      controller.setNotificationTexts(title: 'First', body: 'One');
      await pumpEventQueue();

      expect(platform.activations.single.title, 'First');
      expect(platform.activations.single.body, 'One');
      expect(controller.active, isTrue);
    });

    test('refreshes a running keep-alive with the new texts', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      controller.setNotificationTexts(title: 'First', body: 'One');
      await pumpEventQueue();
      expect(platform.activations, hasLength(2));

      controller.setNotificationTexts(title: 'Second', body: 'Two');
      await pumpEventQueue();

      expect(platform.activations, hasLength(3));
      expect(platform.activations.last.title, 'Second');
      expect(platform.activations.last.body, 'Two');
      expect(controller.errorCode, isNull);
    });

    test('does not re-activate for unchanged texts', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      expect(platform.activations, hasLength(1));

      controller.setNotificationTexts(title: 'Test', body: 'Test app');
      await pumpEventQueue();

      expect(platform.activations, hasLength(1));
    });

    test('a failed refresh is recorded and leaves the keep-alive on', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);

      platform.activateError = StateError('service refused');
      controller.setNotificationTexts(title: 'Second', body: 'Two');
      await pumpEventQueue();

      expect(controller.errorCode, 'background_failed');
      expect(controller.active, isTrue);
    });
  });

  group('disable', () {
    test('stops the app-wide keep-alive and persists the off choice', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      expect(controller.active, isTrue);
      expect(platform.activations, hasLength(1));

      await controller.disable();

      expect(controller.enabled, isFalse);
      expect(controller.active, isFalse);
      expect(store.enabled, isFalse);
      expect(store.writes, [false]);
      expect(platform.deactivations, 1);
    });

    test('a later server start no longer activates anything', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      await controller.disable();
      platform.calls.clear();

      await controller.syncLocalServer(running: true);

      expect(controller.active, isFalse);
      expect(platform.calls, isEmpty);
    });

    test('is a no-op when nothing is on', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);
      platform.calls.clear();

      await controller.disable();

      expect(store.writes, isEmpty);
      expect(platform.calls, isEmpty);
    });
  });
}
