// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

/// The app's palette. Chrome is a tinted graphite; one teal is the only
/// saturated colour, and it is spent on what is live. Amber marks the relay
/// detour, red marks something broken.
@immutable
final class DshColors extends ThemeExtension<DshColors> {
  /// Creates a palette.
  const DshColors({
    required this.backdrop,
    required this.surface,
    required this.raised,
    required this.hairline,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.onAccent,
    required this.relay,
    required this.danger,
    required this.scrim,
  });

  /// The night shift: a green-black desk under a tuned dial.
  static const dark = DshColors(
    backdrop: Color(0xFF0B110F),
    surface: Color(0xFF111917),
    raised: Color(0xFF17211E),
    hairline: Color(0xFF25322E),
    ink: Color(0xFFE9EFEC),
    inkSecondary: Color(0xFF9CAAA5),
    inkMuted: Color(0xFF6C7A75),
    accent: Color(0xFF3ED3B8),
    onAccent: Color(0xFF042723),
    relay: Color(0xFFE0A85C),
    danger: Color(0xFFE0705F),
    scrim: Color(0xCC060A09),
  );

  /// Daylight: paper and ink, the same teal reading darker.
  static const light = DshColors(
    backdrop: Color(0xFFF2F4F0),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFF7F8F5),
    hairline: Color(0xFFDDE3DE),
    ink: Color(0xFF121815),
    inkSecondary: Color(0xFF56625C),
    inkMuted: Color(0xFF7C8983),
    accent: Color(0xFF0C7164),
    onAccent: Color(0xFFFFFFFF),
    relay: Color(0xFF9A6A17),
    danger: Color(0xFFB4422F),
    scrim: Color(0x66060A09),
  );

  /// The page.
  final Color backdrop;

  /// Cards and bars that sit on the page.
  final Color surface;

  /// The next step up, for inset rows and pressed states.
  final Color raised;

  /// The one-pixel rule between things.
  final Color hairline;

  /// Primary text and the direct path.
  final Color ink;

  /// Labels and explanations.
  final Color inkSecondary;

  /// Legends and metadata.
  final Color inkMuted;

  /// The live colour: the connect button, the online dot, links.
  final Color accent;

  /// Text on [accent].
  final Color onAccent;

  /// A relayed path: a detour worth seeing.
  final Color relay;

  /// Failures and destructive actions.
  final Color danger;

  /// Modal dimming.
  final Color scrim;

  /// The palette the ambient theme asks for.
  static DshColors of(BuildContext context) =>
      Theme.of(context).extension<DshColors>()!;

  @override
  DshColors copyWith() => this;

  @override
  DshColors lerp(DshColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return DshColors(
      backdrop: mix(backdrop, other.backdrop),
      surface: mix(surface, other.surface),
      raised: mix(raised, other.raised),
      hairline: mix(hairline, other.hairline),
      ink: mix(ink, other.ink),
      inkSecondary: mix(inkSecondary, other.inkSecondary),
      inkMuted: mix(inkMuted, other.inkMuted),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      relay: mix(relay, other.relay),
      danger: mix(danger, other.danger),
      scrim: mix(scrim, other.scrim),
    );
  }
}

/// A 4-pixel spacing scale; every gap in the app is one of these.
abstract final class DshSpace {
  /// 4.
  static const double xxs = 4;

  /// 8.
  static const double xs = 8;

  /// 12.
  static const double sm = 12;

  /// 16.
  static const double md = 16;

  /// 20.
  static const double lg = 20;

  /// 24.
  static const double xl = 24;

  /// 32.
  static const double xxl = 32;

  /// 40.
  static const double huge = 40;
}

/// Radii nest: the outer surface is wider than the controls inside it.
abstract final class DshRadius {
  /// 22: pages' big panels and sheets.
  static const double panel = 22;

  /// 14: controls and inset rows.
  static const double control = 14;

  /// 10: chips and small plates.
  static const double chip = 10;

  /// A pill.
  static const double pill = 999;
}

/// Named transitions, so the app moves the same way everywhere.
abstract final class DshMotion {
  /// Hover, press, colour: 140 ms.
  static const Duration quick = Duration(milliseconds: 140);

  /// A state change, still fast: 240 ms.
  static const Duration state = Duration(milliseconds: 240);

  /// The trace drawing itself and path changes: 560 ms.
  static const Duration trace = Duration(milliseconds: 560);

  /// The standard easing.
  static const Curve ease = Curves.easeOutCubic;

  /// Entering content.
  static const Curve enter = Curves.easeOutQuart;
}

/// Type. Plex Sans for the interface, Plex Mono for every number, port, key
/// and address; CJK falls back to the platform's own face.
abstract final class DshType {
  /// The family bundled for text.
  static const String sansFamily = 'PlexSans';

  /// The family bundled for figures.
  static const String monoFamily = 'PlexMono';

  /// Faces that carry Chinese, Japanese and Korean glyphs on the platforms we
  /// ship, in order of likelihood.
  static const List<String> cjkFallback = [
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
    'WenQuanYi Micro Hei',
    'Heiti SC',
  ];

  /// A sans-serif style.
  static TextStyle sans({
    required double size,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.4,
    double letterSpacing = 0,
  }) => TextStyle(
    fontFamily: sansFamily,
    fontFamilyFallback: cjkFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
  );

  /// A monospaced style for figures.
  static TextStyle mono({
    required double size,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.3,
    double letterSpacing = 0,
  }) => TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: cjkFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

/// Builds the text theme both brightnesses share.
TextTheme buildTextTheme(DshColors colors) => TextTheme(
  displayLarge: DshType.sans(
    size: 34,
    weight: FontWeight.w600,
    color: colors.ink,
    height: 1.15,
    letterSpacing: -0.6,
  ),
  displayMedium: DshType.sans(
    size: 28,
    weight: FontWeight.w600,
    color: colors.ink,
    height: 1.2,
    letterSpacing: -0.4,
  ),
  headlineSmall: DshType.sans(
    size: 22,
    weight: FontWeight.w600,
    color: colors.ink,
    height: 1.25,
    letterSpacing: -0.2,
  ),
  titleLarge: DshType.sans(
    size: 19,
    weight: FontWeight.w600,
    color: colors.ink,
    height: 1.3,
  ),
  titleMedium: DshType.sans(
    size: 16,
    weight: FontWeight.w500,
    color: colors.ink,
    height: 1.35,
  ),
  titleSmall: DshType.sans(
    size: 14,
    weight: FontWeight.w500,
    color: colors.ink,
    height: 1.35,
  ),
  bodyLarge: DshType.sans(size: 15, color: colors.ink, height: 1.5),
  bodyMedium: DshType.sans(size: 14, color: colors.ink, height: 1.5),
  bodySmall: DshType.sans(size: 13, color: colors.inkSecondary, height: 1.45),
  labelLarge: DshType.sans(
    size: 15,
    weight: FontWeight.w600,
    color: colors.ink,
    height: 1.2,
  ),
  labelMedium: DshType.sans(
    size: 12,
    weight: FontWeight.w500,
    color: colors.inkSecondary,
    height: 1.2,
    letterSpacing: 0.7,
  ),
  labelSmall: DshType.sans(
    size: 11,
    weight: FontWeight.w500,
    color: colors.inkMuted,
    height: 1.2,
    letterSpacing: 0.5,
  ),
);

/// A section label: small, tracked, quiet. Reused so headings look alike.
TextStyle sectionLabelStyle(DshColors colors) => DshType.sans(
  size: 11,
  weight: FontWeight.w600,
  color: colors.inkMuted,
  height: 1.2,
  letterSpacing: 1.1,
);
