// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:url_launcher/url_launcher.dart';

/// Opens a URL outside the app. Injected so tests can record the intent
/// instead of launching a browser.
typedef LinkOpener = Future<bool> Function(Uri url);

/// The default opener: the system's browser, where the user already lives.
Future<bool> openInSystemBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
