// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Guards the embedded Harness page against top-level documents that a page's
/// window requests can leave in its place.
///
/// The WebView opens `window.open()`/`target="_blank"` requests in an in-app
/// window (see `BrowserScreen`), so this is the recovery path for an engine
/// that still navigates the page itself to the new window's first document —
/// `about:blank` in the sign-in flow.
library;

/// Whether [scheme] names a document outside the http(s) Harness surface.
///
/// A missing scheme is not foreign: the engine then reports no URL at all.
bool browserIsForeignTopLevelDocument(String? scheme) =>
    scheme != null && scheme != 'http' && scheme != 'https';

/// The URL that puts the Harness page back after a foreign document.
///
/// [origin] is preferred: the page already exchanged its launch token for the
/// origin's cookie. [launchUri] is the fallback for a page that never minted
/// one.
Uri? browserRecoveryTarget({required Uri? origin, required Uri? launchUri}) =>
    origin ?? launchUri;
