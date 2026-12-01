// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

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

  /// The same, already initialized: the normal state before the UI exists.
  Future<BackgroundRunController> initialized(
    FakeBackgroundRunPlatform platform,
    MemoryBackgroundRunStore store,
  ) async {
    final controller = testController(platform, store);
    await controller.init();
    // The app shell supplies this from the first frame; tests do the same so
    // a persisted opt-in can start its keep-alive.
    controller.setNotificationTexts(title: 'Test', body: 'Test server');
    return controller;
  }

  group('init', () {
    test('reads the stored opt-in and the platform status', () async {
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
      expect(controller.active, isFalse);
      expect(controller.busy, isFalse);
      expect(controller.notificationsGranted, isFalse);
      expect(controller.batteryUnrestricted, isFalse);
      expect(controller.errorCode, isNull);
      expect(platform.calls, ['status']);
    });

    test('a damaged preference is off, not an error', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true)..readError = true;
      final controller = await initialized(platform, store);

      expect(controller.enabled, isFalse);
      expect(controller.errorCode, isNull);
    });

    test('a changing permission stops a running keep-alive', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      await controller.syncLocalServer(running: true);
      expect(controller.active, isTrue);

      // The user revoked the required permission in system settings.
      platform.statusValue = backgroundStatus(authorized: false);
      await controller.init();

      expect(controller.active, isFalse);
      expect(platform.deactivations, 1);
    });
  });

  group('notification text', () {
    test('waits for the first localized text before activating', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = testController(platform, store);
      await controller.init();
      await controller.syncLocalServer(running: true);

      // Adopting a saved server runs before the first frame, when the locale
      // (and its notification text) is not available yet.
      expect(controller.active, isFalse);

      controller.setNotificationTexts(
        title: 'Travel DSH',
        body: 'Tap to return.',
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.active, isTrue);
      expect(platform.activations.single.title, 'Travel DSH');
      expect(platform.activations.single.body, 'Tap to return.');
    });
  });

  group('enable', () {
    test('persists and activates when the server is running', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore();
      final controller = await initialized(platform, store);
      await controller.syncLocalServer(running: true);
      expect(platform.activations, isEmpty);

      await controller.enable(
        notificationTitle: 'Travel DSH',
        notificationBody: 'Tap to return.',
      );

      expect(store.enabled, isTrue);
      expect(store.writes, [true]);
      expect(controller.enabled, isTrue);
      expect(controller.active, isTrue);
      expect(controller.errorCode, isNull);
      expect(platform.activations.single.title, 'Travel DSH');
      expect(platform.activations.single.body, 'Tap to return.');
    });

    test(
      'persists without activating when the server is not running',
      () async {
        final platform = FakeBackgroundRunPlatform();
        final store = MemoryBackgroundRunStore();
        final controller = await initialized(platform, store);

        await controller.enable(notificationTitle: 't', notificationBody: 'b');

        expect(store.enabled, isTrue);
        expect(controller.enabled, isTrue);
        expect(controller.active, isFalse);
        expect(platform.activations, isEmpty);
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
      await controller.syncLocalServer(running: true);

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
      await controller.syncLocalServer(running: true);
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
        await controller.syncLocalServer(running: true);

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
      'activates while the server runs and stops once when it stops',
      () async {
        final platform = FakeBackgroundRunPlatform();
        final store = MemoryBackgroundRunStore(enabled: true);
        final controller = await initialized(platform, store);

        await controller.syncLocalServer(running: true);
        expect(controller.active, isTrue);
        await controller.syncLocalServer(running: true);
        expect(platform.activations, hasLength(1));

        await controller.syncLocalServer(running: false);
        expect(controller.active, isFalse);
        expect(platform.deactivations, 1);
        await controller.syncLocalServer(running: false);
        expect(platform.deactivations, 1);

        // A restart brings the keep-alive back with the same notification.
        await controller.syncLocalServer(running: true);
        expect(controller.active, isTrue);
        expect(platform.activations, hasLength(2));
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

    test('never throws when the platform refuses to start', () async {
      final platform = FakeBackgroundRunPlatform();
      platform.activateError = StateError('foreground service refused');
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);

      await controller.syncLocalServer(running: true);

      expect(controller.active, isFalse);
      expect(controller.errorCode, 'background_failed');
    });

    test('retries the next time the server starts', () async {
      final platform = FakeBackgroundRunPlatform();
      platform.activateError = StateError('foreground service refused');
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      await controller.syncLocalServer(running: true);
      expect(controller.active, isFalse);

      platform.activateError = null;
      await controller.syncLocalServer(running: true);

      expect(controller.active, isTrue);
      expect(controller.errorCode, isNull);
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
      await controller.syncLocalServer(running: true);
      expect(platform.notificationRequests, 0);

      await controller.grantMissingPermission();

      expect(platform.notificationRequests, 1);
      expect(platform.batteryRequests, 1);
      expect(controller.notificationsGranted, isTrue);
      expect(controller.batteryUnrestricted, isTrue);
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
    test('is used by an activation that happens later', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);

      controller.setNotificationTexts(title: 'First', body: 'One');
      expect(platform.activations, isEmpty);

      await controller.syncLocalServer(running: true);

      expect(platform.activations.single.title, 'First');
      expect(platform.activations.single.body, 'One');
    });

    test('refreshes a running keep-alive with the new texts', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      controller.setNotificationTexts(title: 'First', body: 'One');
      await controller.syncLocalServer(running: true);
      expect(platform.activations, hasLength(1));

      controller.setNotificationTexts(title: 'Second', body: 'Two');
      await pumpEventQueue();

      expect(platform.activations, hasLength(2));
      expect(platform.activations.last.title, 'Second');
      expect(platform.activations.last.body, 'Two');
      expect(controller.errorCode, isNull);
    });

    test('does not re-activate for unchanged texts', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      controller.setNotificationTexts(title: 'First', body: 'One');
      await controller.syncLocalServer(running: true);
      expect(platform.activations, hasLength(1));

      controller.setNotificationTexts(title: 'First', body: 'One');
      await pumpEventQueue();

      expect(platform.activations, hasLength(1));
    });

    test('a failed refresh is recorded like any platform failure', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      await controller.syncLocalServer(running: true);

      platform.activateError = StateError('service refused');
      controller.setNotificationTexts(title: 'Second', body: 'Two');
      await pumpEventQueue();

      expect(controller.errorCode, 'background_failed');
    });
  });

  group('disable', () {
    test('stops the keep-alive and persists the off choice', () async {
      final platform = FakeBackgroundRunPlatform();
      final store = MemoryBackgroundRunStore(enabled: true);
      final controller = await initialized(platform, store);
      await controller.syncLocalServer(running: true);
      expect(controller.active, isTrue);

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
