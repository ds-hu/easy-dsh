// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/widgets.dart';

import 'harness_downloads.dart';

/// Makes the app's one [HarnessDownloadController] available to the Harness
/// screen.
///
/// The controller lives above the navigator with the rest of the app's
/// services: the page it serves is kept alive between visits to the screen, so
/// the controller must be too, or a transfer that started before the user left
/// would have no handler to finish in.
final class DownloadScope extends InheritedWidget {
  /// Creates the scope.
  const DownloadScope({
    super.key,
    required this.controller,
    required super.child,
  });

  /// The controller the Harness page reports downloads to.
  final HarnessDownloadController controller;

  /// The controller, when the widget tree was built with one.
  ///
  /// Tests and screenshots that never open a WebView leave it out; the
  /// Harness screen then does not install the download bridge.
  static HarnessDownloadController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DownloadScope>()?.controller;

  @override
  bool updateShouldNotify(DownloadScope oldWidget) =>
      controller != oldWidget.controller;
}
