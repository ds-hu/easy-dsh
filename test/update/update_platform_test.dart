// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/update/update_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(ChannelUpdatePlatform.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('supportedAbis returns what the native side reports', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'supportedAbis');
      return <String>['arm64-v8a', 'armeabi-v7a'];
    });
    final platform = const ChannelUpdatePlatform();

    expect(await platform.supportedAbis(), <String>[
      'arm64-v8a',
      'armeabi-v7a',
    ]);
  });

  test(
    'supportedAbis degrades to an empty list on a platform failure',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'failed');
      });
      final platform = const ChannelUpdatePlatform();

      expect(await platform.supportedAbis(), isEmpty);
    },
  );

  test(
    'supportedAbis degrades to an empty list with no native channel',
    () async {
      final platform = const ChannelUpdatePlatform();

      expect(await platform.supportedAbis(), isEmpty);
    },
  );

  test('installApk passes the path and reports a launched installer', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final platform = const ChannelUpdatePlatform();

    final result = await platform.installApk('/cache/updates/easy-dsh.apk');

    expect(result.launched, isTrue);
    expect(calls.single.method, 'installApk');
    expect(
      calls.single.arguments,
      containsPair('path', '/cache/updates/easy-dsh.apk'),
    );
  });

  test('installApk translates the native failure codes', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'signatureMismatch',
        message: 'the APK is signed with a different key',
      );
    });
    final platform = const ChannelUpdatePlatform();

    final result = await platform.installApk('/cache/updates/easy-dsh.apk');

    expect(result.launched, isFalse);
    expect(result.failure, UpdateInstallFailure.signatureMismatch);
    expect(result.detail, 'the APK is signed with a different key');
  });

  test('installApk reports every known native failure code', () async {
    final expected = <String, UpdateInstallFailure>{
      'permissionDenied': UpdateInstallFailure.permissionDenied,
      'signatureMismatch': UpdateInstallFailure.signatureMismatch,
      'fileMissing': UpdateInstallFailure.fileMissing,
      'noInstaller': UpdateInstallFailure.noInstaller,
      'unsupported': UpdateInstallFailure.unsupported,
      'surprising': UpdateInstallFailure.failed,
    };
    final platform = const ChannelUpdatePlatform();
    for (final entry in expected.entries) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: entry.key);
      });
      final result = await platform.installApk('/cache/updates/easy-dsh.apk');
      expect(result.failure, entry.value, reason: entry.key);
    }
  });

  test(
    'openInstallSettings asks the native side for the settings page',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final platform = const ChannelUpdatePlatform();

      expect(await platform.openInstallSettings(), isTrue);
      expect(calls.single.method, 'openInstallSettings');
    },
  );

  test('openInstallSettings returns false with no native channel', () async {
    final platform = const ChannelUpdatePlatform();

    expect(await platform.openInstallSettings(), isFalse);
  });

  test('installApk reports unsupported with no native channel', () async {
    final platform = const ChannelUpdatePlatform();

    final result = await platform.installApk('/cache/updates/easy-dsh.apk');

    expect(result.failure, UpdateInstallFailure.unsupported);
  });
}
