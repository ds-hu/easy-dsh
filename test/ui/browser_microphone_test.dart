// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/microphone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

/// A gate that records how often the OS was asked and answers [answer].
final class _FakePermission implements MicrophonePermission {
  _FakePermission({this.answer = true});

  bool answer;
  int calls = 0;

  @override
  Future<bool> ensure() async {
    calls++;
    return answer;
  }
}

PermissionRequest _request({
  String origin = 'https://harness.example',
  List<PermissionResourceType> resources = const [
    PermissionResourceType.MICROPHONE,
  ],
}) => PermissionRequest(origin: WebUri(origin), resources: resources);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BrowserMicrophone', () {
    test('grants the page own origin after the OS permission', () async {
      final permission = _FakePermission();
      final microphone = BrowserMicrophone(permission: permission);

      final response = await microphone.handle(
        _request(),
        pageUrl: Uri.parse('https://harness.example/chat?session=1#tail'),
      );

      expect(response?.action, PermissionResponseAction.GRANT);
      expect(response?.resources, [PermissionResourceType.MICROPHONE]);
      expect(permission.calls, 1);
    });

    test('normalises the default port and host case', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(origin: 'https://Harness.Example:443'),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.GRANT);
    });

    test('keeps a non-default port significant', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(origin: 'http://127.0.0.1:3080'),
        pageUrl: Uri.parse('http://127.0.0.1:3081/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies another origin without asking the OS', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(),
        pageUrl: Uri.parse('https://other.example/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies when the page URL is unknown', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(_request(), pageUrl: null);

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies a non-http origin, even when both sides match', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(origin: 'file:///tmp/harness.html'),
        pageUrl: Uri.parse('file:///tmp/harness.html'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies a camera request', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(resources: const [PermissionResourceType.CAMERA]),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies camera and microphone together', () async {
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(
          resources: const [PermissionResourceType.CAMERA_AND_MICROPHONE],
        ),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });

    test('denies when the OS permission is refused', () async {
      final gate = _FakePermission(answer: false);
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 1);
    });

    test('prompts on a platform whose WebView asks by itself', () async {
      const microphone = BrowserMicrophone();

      final response = await microphone.handle(
        _request(),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.PROMPT);
      expect(response?.resources, [PermissionResourceType.MICROPHONE]);
    });

    test('denies a cross-origin iframe request', () async {
      // The top-level page is the Harness, but the frame that asked is a
      // third-party origin embedded in it.
      final gate = _FakePermission();
      final microphone = BrowserMicrophone(permission: gate);

      final response = await microphone.handle(
        _request(origin: 'https://widget.example'),
        pageUrl: Uri.parse('https://harness.example/'),
      );

      expect(response?.action, PermissionResponseAction.DENY);
      expect(gate.calls, 0);
    });
  });

  group('ChannelMicrophonePermission', () {
    const channel = MethodChannel(ChannelMicrophonePermission.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('passes the native answer through', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'ensurePermission');
        return true;
      });

      expect(await const ChannelMicrophonePermission().ensure(), isTrue);
    });

    test('a refusal is false', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => false);

      expect(await const ChannelMicrophonePermission().ensure(), isFalse);
    });

    test('a missing native side is a denial, not a crash', () async {
      expect(await const ChannelMicrophonePermission().ensure(), isFalse);
    });

    test('a platform error is a denial, not a crash', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'busy');
      });

      expect(await const ChannelMicrophonePermission().ensure(), isFalse);
    });
  });
}
