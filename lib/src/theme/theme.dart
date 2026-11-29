// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// The app's two themes. They differ only in tone: the same graphite desk in
/// the dark, the same paper in the light, and the same single teal.
abstract final class EasyTheme {
  /// The ambient theme for [brightness].
  static ThemeData of(Brightness brightness) {
    final colors = brightness == Brightness.dark
        ? DshColors.dark
        : DshColors.light;
    final base = brightness == Brightness.dark
        ? ThemeData.dark(useMaterial3: true)
        : ThemeData.light(useMaterial3: true);
    final textTheme = buildTextTheme(colors);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      primaryContainer: colors.accent,
      onPrimaryContainer: colors.onAccent,
      secondary: colors.relay,
      onSecondary: colors.onAccent,
      error: colors.danger,
      onError: colors.onAccent,
      surface: colors.surface,
      onSurface: colors.ink,
      onSurfaceVariant: colors.inkSecondary,
      outline: colors.hairline,
      outlineVariant: colors.hairline,
      shadow: Colors.black,
      scrim: colors.scrim,
      inverseSurface: colors.ink,
      onInverseSurface: colors.backdrop,
    );
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.backdrop,
      canvasColor: colors.backdrop,
      cardColor: colors.surface,
      dividerColor: colors.hairline,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: colors.raised.withValues(alpha: 0.6),
      extensions: [colors],
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.backdrop,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: colors.surface,
        modalBarrierColor: colors.scrim,
        showDragHandle: false,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(DshRadius.panel),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DshRadius.panel),
          side: BorderSide(color: colors.hairline),
        ),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colors.inkSecondary,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.ink,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colors.backdrop,
        ),
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.all(DshSpace.md),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DshRadius.control),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: colors.onAccent,
          disabledBackgroundColor: colors.raised,
          disabledForegroundColor: colors.inkMuted,
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: DshSpace.lg),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.control),
          ),
          textStyle: textTheme.labelLarge,
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.ink,
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: DshSpace.lg),
          side: BorderSide(color: colors.hairline),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.control),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.accent,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: DshSpace.md),
          textStyle: textTheme.labelLarge?.copyWith(color: colors.accent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.control),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colors.inkSecondary,
          minimumSize: const Size(40, 40),
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.control),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.raised,
        hintStyle: textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
        labelStyle: textTheme.bodySmall,
        floatingLabelStyle: textTheme.bodySmall,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DshSpace.md,
          vertical: DshSpace.sm + 2,
        ),
        border: _inputBorder(colors.hairline),
        enabledBorder: _inputBorder(colors.hairline),
        focusedBorder: _inputBorder(colors.accent),
        errorBorder: _inputBorder(colors.danger),
        focusedErrorBorder: _inputBorder(colors.danger),
        errorStyle: textTheme.bodySmall?.copyWith(color: colors.danger),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.ink,
          borderRadius: BorderRadius.circular(DshRadius.chip),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: colors.backdrop),
        waitDuration: const Duration(milliseconds: 400),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        thumbColor: WidgetStatePropertyAll(
          colors.inkMuted.withValues(alpha: 0.4),
        ),
        radius: const Radius.circular(DshRadius.pill),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
    );
  }

  static OutlineInputBorder _inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(DshRadius.control),
    borderSide: BorderSide(color: color),
  );

  /// The system overlays for a dark-tinted page: light icons on the bar.
  static const SystemUiOverlayStyle overlays = SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.light,
  );

  /// Light theme overlays for the daylight palette.
  static const SystemUiOverlayStyle overlaysLight = SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.dark,
  );
}
