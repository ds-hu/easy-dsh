// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/widgets.dart';

import 'app_model.dart';

/// Makes the [AppModel] available to the widget tree and rebuilds dependents
/// when it changes.
final class AppScope extends InheritedNotifier<AppModel> {
  /// Creates the scope.
  const AppScope({super.key, required AppModel model, required super.child})
    : super(notifier: model);

  /// The model, subscribing the caller to changes.
  static AppModel of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this widget');
    return scope!.notifier!;
  }

  /// The model, without subscribing (for callbacks).
  static AppModel read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this widget');
    return scope!.notifier!;
  }
}
