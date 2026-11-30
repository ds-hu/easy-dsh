// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

/// Keeps the Harness page clear of the system UI drawn over it.
///
/// The app paints edge to edge (Flutter's default on modern Android and iOS),
/// so the system navigation bar is drawn on top of the app: without this the
/// bar covers the Harness's bottom row — the chat composer on a phone. The
/// [SafeArea] reserves exactly the bar's height, whatever the device reports,
/// so the page ends above it and the app's background fills the strip.
///
/// It consumes [MediaQueryData.padding] and deliberately leaves the top alone:
/// the browser bar ([TopBar]) already handles the status bar itself. The bottom
/// inset is gone while the keyboard is up (`padding` excludes the keyboard,
/// which covers the navigation bar), and the surrounding [Scaffold] shrinks the
/// body by the keyboard instead, so the page and the keyboard never get two
/// bottom gaps stacked on each other.
class BrowserSafeArea extends StatelessWidget {
  /// Creates the inset around the browser body.
  const BrowserSafeArea({super.key, required this.child});

  /// The browser body: the Harness page, its offline state or an external pane.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(top: false, child: child);
  }
}
