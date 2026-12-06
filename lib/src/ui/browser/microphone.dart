// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The operating system's microphone permission, where the platform has one
/// the app has to ask for.
///
/// Android needs a runtime permission before its WebView may hand audio
/// capture to a page. iOS, macOS and Windows let WebKit or WebView2 show their
/// own capture prompt, so they use a [BrowserMicrophone] without a gate.
abstract interface class MicrophonePermission {
  /// Whether the app may record audio, asking the user when needed.
  Future<bool> ensure();
}

/// The microphone policy for the in-app Harness page.
///
/// A Harness page, or a plugin inside it, may call `getUserMedia` for voice
/// input. The WebView asks the app before it grants that capture, and this
/// class answers for exactly two things:
///
/// - the request must come from the page's own origin, not from a third-party
///   frame or a popup; the page URL is read from the WebView at request time,
///   so a redirected or still-loading page is compared by its real origin;
/// - only the microphone is grantable. Camera resources are denied, even when
///   the page asks for camera and microphone together, because the app has no
///   product reason to hand a page the camera.
///
/// Android additionally asks the OS for `RECORD_AUDIO` through [permission]
/// and grants the page only after that answer. The other platforms return
/// [PermissionResponseAction.PROMPT] and let WebKit or WebView2 show their own
/// consent UI, which is backed by the usage description in the app bundle.
final class BrowserMicrophone {
  /// Creates the policy over an optional OS permission gate.
  const BrowserMicrophone({this.permission});

  /// The policy for the platform this build runs on.
  factory BrowserMicrophone.platformDefault() => BrowserMicrophone(
    permission: Platform.isAndroid ? const ChannelMicrophonePermission() : null,
  );

  /// The OS permission to ask before granting on Android; null on platforms
  /// whose WebView shows its own capture prompt.
  final MicrophonePermission? permission;

  /// Answers [request] for a page whose top-level URL is [pageUrl].
  ///
  /// Returns a denial when the page is unknown, the request is for another
  /// origin, or the request asks for anything besides the microphone.
  Future<PermissionResponse?> handle(
    PermissionRequest request, {
    required Uri? pageUrl,
  }) async {
    final requestOrigin = _originOf(request.origin);
    final pageOrigin = pageUrl == null ? null : _originOf(pageUrl);
    if (requestOrigin == null ||
        pageOrigin == null ||
        requestOrigin != pageOrigin) {
      return _deny();
    }
    if (!_asksOnlyForMicrophone(request.resources)) return _deny();

    final gate = permission;
    if (gate == null) {
      // WebKit (iOS, macOS) and WebView2 (Windows) have their own prompt.
      return PermissionResponse(
        action: PermissionResponseAction.PROMPT,
        resources: const [PermissionResourceType.MICROPHONE],
      );
    }
    return await gate.ensure() ? _grant() : _deny();
  }

  /// The origin of an http(s) document, or null when it has none.
  ///
  /// The port is normalised through [Uri.port], which supplies the scheme's
  /// default, so `https://host` and `https://host:443` are the same origin.
  static Uri? _originOf(Uri? uri) {
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return null;
    return Uri(scheme: scheme, host: host, port: uri.port);
  }

  static bool _asksOnlyForMicrophone(List<PermissionResourceType> resources) =>
      resources.length == 1 &&
      resources.single == PermissionResourceType.MICROPHONE;

  static PermissionResponse _grant() => PermissionResponse(
    action: PermissionResponseAction.GRANT,
    resources: const [PermissionResourceType.MICROPHONE],
  );

  static PermissionResponse _deny() =>
      PermissionResponse(action: PermissionResponseAction.DENY);
}

/// The Android side of [MicrophonePermission]: requests `RECORD_AUDIO` once
/// and reports the answer after the system dialog.
final class ChannelMicrophonePermission implements MicrophonePermission {
  /// Creates the gate over [channel] (a test seam).
  const ChannelMicrophonePermission({
    this.channel = const MethodChannel(channelName),
  });

  /// The channel the Android native side registers.
  static const String channelName = 'easy_dsh/microphone';

  /// The channel this gate talks on.
  final MethodChannel channel;

  @override
  Future<bool> ensure() async {
    try {
      return await channel.invokeMethod<bool>('ensurePermission') ?? false;
    } on MissingPluginException {
      // A build without the native side denies rather than grants.
      return false;
    } on PlatformException {
      // A busy or unavailable request is a denial; the page can ask again.
      return false;
    }
  }
}
