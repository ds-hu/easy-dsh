// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/generated/app_localizations.dart';
import 'state/app_model.dart';
import 'state/scope.dart';
import 'theme/theme.dart';
import 'ui/servers/servers_screen.dart';

/// The application: one model, two themes, and the server list as home.
final class EasyDshApp extends StatelessWidget {
  /// Creates the app over [model].
  const EasyDshApp({super.key, required this.model, this.home});

  /// The app state.
  final AppModel model;

  /// The first screen; tests pass a screen of their own.
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      model: model,
      child: MaterialApp(
        onGenerateTitle: (context) => AppLocalizations.of(context).appName,
        debugShowCheckedModeBanner: false,
        theme: EasyTheme.of(Brightness.light),
        darkTheme: EasyTheme.of(Brightness.dark),
        themeMode: ThemeMode.system,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home ?? const ServersScreen(),
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: dark ? EasyTheme.overlays : EasyTheme.overlaysLight,
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}
