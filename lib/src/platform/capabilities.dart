// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

/// How the harness UI is shown on this platform.
enum BrowserMode {
  /// An in-app WebView (`flutter_inappwebview`): Android, iOS, macOS, Windows.
  embedded,

  /// The default browser, with the tunnel still running in the app (Linux,
  /// where the Flutter plugin ecosystem has no embeddable WebView).
  external,
}

extension BrowserModeX on BrowserMode {
  /// Whether the harness is drawn by the app itself.
  bool get hasWebView => this == BrowserMode.embedded;
}

/// What this build can do on the platform it runs on. One place to look, so
/// no screen asks `Platform.is…` on its own.
abstract final class Capabilities {
  /// Whether the harness UI can be embedded in the app.
  static BrowserMode get browserMode =>
      Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows
      ? BrowserMode.embedded
      : BrowserMode.external;

  /// Whether a camera QR scanner is available (`mobile_scanner`).
  static bool get cameraScanner =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  /// Whether the platform is a desktop one, for layout hints.
  static bool get desktop =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;
}
