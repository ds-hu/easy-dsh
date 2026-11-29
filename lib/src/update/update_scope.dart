// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/widgets.dart';

import 'update_controller.dart';

/// Makes the [UpdateController] available to the widget tree.
///
/// The controller only exists when the app was started by the real `main()`;
/// widget tests and screenshots pump `EasyDshApp` without one, so the Settings page
/// shows no update group and never touches the network on its own.
final class UpdateScope extends InheritedNotifier<UpdateController> {
  /// Creates the scope over [controller], which may be null when this build has
  /// no updater.
  const UpdateScope({
    super.key,
    required UpdateController? controller,
    required super.child,
  }) : super(notifier: controller);

  /// The controller, subscribing the caller to its changes; null when this
  /// build has no updater.
  static UpdateController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UpdateScope>()?.notifier;
}
