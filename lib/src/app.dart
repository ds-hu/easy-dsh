// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/generated/app_localizations.dart';
import 'state/app_model.dart';
import 'state/scope.dart';
import 'theme/theme.dart';
import 'ui/assistants/assistants_screen.dart';
import 'ui/update/update_prompt.dart';
import 'update/update_controller.dart';
import 'update/update_scope.dart';

/// The application: one model, two themes, and the book of assistants as home.
final class EasyDshApp extends StatelessWidget {
  /// Creates the app over [model].
  const EasyDshApp({super.key, required this.model, this.update, this.home});

  /// The app state.
  final AppModel model;

  /// The app-update controller, when this run checks for updates.
  ///
  /// Only `main()` creates one, so tests and screenshots never see an update
  /// section and never touch the network on their own.
  final UpdateController? update;

  /// The first screen; tests pass a screen of their own.
  ///
  /// The real app leaves it null: the home screen then carries the launch
  /// update prompt. A test-owned first screen keeps its run free of the
  /// prompt, so a manually started check never opens a dialog over it.
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      model: model,
      child: UpdateScope(
        controller: update,
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: model.appearance,
          builder: (context, themeMode, child) => MaterialApp(
            onGenerateTitle: (context) => AppLocalizations.of(context).appName,
            debugShowCheckedModeBanner: false,
            theme: EasyTheme.of(Brightness.light),
            darkTheme: EasyTheme.of(Brightness.dark),
            // The user's choice, or the platform's while it is still "system".
            themeMode: themeMode,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: home ?? const UpdatePromptHost(child: AssistantsScreen()),
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: dark ? EasyTheme.overlays : EasyTheme.overlaysLight,
                child: child ?? const SizedBox.shrink(),
              );
            },
          ),
        ),
      ),
    );
  }
}
