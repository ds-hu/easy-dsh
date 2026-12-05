// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/background/background_run_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = ChannelBackgroundRunPlatform.channel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  /// The platform wrapper as it runs on a phone; the mobile override lets the
  /// channel be exercised on a desktop test host.
  const mobile = ChannelBackgroundRunPlatform(mobile: true);

  group('status', () {
    test('parses the native map', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'status');
        return <String, Object?>{
          'supported': true,
          'authorized': true,
          'notificationsGranted': false,
          'batteryUnrestricted': true,
        };
      });

      final status = await mobile.status();

      expect(status.supported, isTrue);
      expect(status.authorized, isTrue);
      expect(status.notificationsGranted, isFalse);
      expect(status.batteryUnrestricted, isTrue);
    });

    test('takes a partial map at face value', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        return <String, Object?>{'supported': true};
      });

      final status = await mobile.status();

      expect(status.supported, isTrue);
      // A native side that cannot say it may start a service holds the
      // keep-alive back; every other missing flag only hides a hint.
      expect(status.authorized, isFalse);
      expect(status.notificationsGranted, isFalse);
      expect(status.batteryUnrestricted, isFalse);
    });

    test('is unsupported for a non-map answer', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => 'nonsense');

      expect((await mobile.status()).supported, isFalse);
    });

    test('is unsupported without a native side', () async {
      final status = await mobile.status();

      expect(status.supported, isFalse);
      expect(status.authorized, isFalse);
    });

    test('is unsupported on a desktop platform', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        fail('the channel must not be asked on a desktop platform');
      });

      final status = await const ChannelBackgroundRunPlatform().status();

      expect(status.supported, isFalse);
    });
  });

  group('permissions', () {
    test('requestNotifications returns the granted answer', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'requestNotifications');
        return true;
      });

      expect(await mobile.requestNotifications(), isTrue);
    });

    test(
      'requestNotifications reports a denial or a missing channel as false',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async => false);
        expect(await mobile.requestNotifications(), isFalse);

        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'busy');
        });
        expect(await mobile.requestNotifications(), isFalse);
      },
    );

    test('requestBatteryExemption returns the exemption answer', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'requestBatteryExemption');
        return true;
      });

      expect(await mobile.requestBatteryExemption(), isTrue);
    });

    test('openBatterySettings reports whether the page opened', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openBatterySettings');
        return false;
      });

      expect(await mobile.openBatterySettings(), isFalse);
    });

    test('a desktop platform answers false without asking', () async {
      expect(
        await const ChannelBackgroundRunPlatform().requestNotifications(),
        isFalse,
      );
      expect(
        await const ChannelBackgroundRunPlatform().requestBatteryExemption(),
        isFalse,
      );
      expect(
        await const ChannelBackgroundRunPlatform().openBatterySettings(),
        isFalse,
      );
    });
  });

  group('keep-alive', () {
    test('activate passes the notification texts and the CPU hint', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen = call;
        return null;
      });

      await mobile.activate(
        title: 'Easy DSH is running in the background',
        body: 'Tap to return to Easy DSH.',
        holdCpu: true,
      );

      expect(seen?.method, 'activate');
      expect(seen?.arguments, <String, Object?>{
        'title': 'Easy DSH is running in the background',
        'body': 'Tap to return to Easy DSH.',
        'holdCpu': true,
      });
    });

    test('activate propagates a platform refusal', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'background', message: 'refused');
      });

      await expectLater(
        mobile.activate(title: 't', body: 'b', holdCpu: false),
        throwsA(isA<PlatformException>()),
      );
    });

    test('activate is refused on a desktop platform', () async {
      await expectLater(
        const ChannelBackgroundRunPlatform().activate(
          title: 't',
          body: 'b',
          holdCpu: false,
        ),
        throwsA(isA<PlatformException>()),
      );
    });

    test(
      'deactivate asks the native side and tolerates a missing channel',
      () async {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });

        await mobile.deactivate();
        expect(calls.single.method, 'deactivate');

        messenger.setMockMethodCallHandler(channel, null);
        await expectLater(mobile.deactivate(), completes);
      },
    );
  });
}
