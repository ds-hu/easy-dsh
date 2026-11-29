// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The identity of one kept-alive Harness page.
///
/// The assistant scopes the page to one saved Harness; the origin scopes it to
/// one server instance, because a restarted local server may bind a new port
/// and the old page would point at a dead origin. The launch token is left out
/// on purpose: a new token for the same origin means the same server, and the
/// page already holds the cookie the token would mint.
String browserPageKey(String assistantId, Uri origin) =>
    '$assistantId|${origin.scheme}://${origin.authority}';

/// Keeps the platform WebView — and with it the page the user was reading —
/// alive between visits to the same Harness.
///
/// A browser tab survives switching away from it; this gives the in-app WebView
/// the same property. Closing the Harness screen only detaches the native view;
/// opening that Harness again reattaches the same page, scroll position and
/// client-side state included, instead of reloading from the root URL.
final class BrowserKeepAlives {
  /// Creates a cache with [dispose], which defaults to the plugin's own
  /// keep-alive cleanup.
  BrowserKeepAlives({
    Future<void> Function(InAppWebViewKeepAlive keepAlive)? dispose,
  }) : _dispose = dispose ?? InAppWebViewController.disposeKeepAlive;

  final Future<void> Function(InAppWebViewKeepAlive keepAlive) _dispose;
  final Map<String, InAppWebViewKeepAlive> _alive = {};

  /// The number of pages currently kept alive.
  int get liveCount => _alive.length;

  /// Whether [key] already has a page waiting to be reattached.
  bool isLive(String key) => _alive.containsKey(key);

  /// Returns the kept-alive page for [key], creating it when this is the first
  /// visit to that Harness origin.
  ///
  /// Only one Harness UI is shown at a time, so a page for another assistant or
  /// another server instance is released first; it could never be reattached
  /// without pointing at a dead origin.
  InAppWebViewKeepAlive acquire(String key) {
    final restored = _alive[key];
    if (restored != null) return restored;
    for (final stale in _alive.keys.toList()) {
      release(stale);
    }
    final created = InAppWebViewKeepAlive();
    _alive[key] = created;
    return created;
  }

  /// Releases the page kept for [key], if any.
  void release(String key) {
    final keepAlive = _alive.remove(key);
    if (keepAlive != null) unawaited(_dispose(keepAlive));
  }

  /// Releases every page kept for [assistantId], whatever origin they name.
  void releaseAssistant(String assistantId) {
    final prefix = '$assistantId|';
    for (final key
        in _alive.keys.where((key) => key.startsWith(prefix)).toList()) {
      release(key);
    }
  }

  /// Releases every kept-alive page.
  void releaseAll() {
    for (final key in _alive.keys.toList()) {
      release(key);
    }
  }
}

/// The app's keep-alive cache.
final BrowserKeepAlives browserKeepAlives = BrowserKeepAlives();
