// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:libtailcat/libtailcat.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../platform/link_opener.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../../update/update_scope.dart';
import '../../version.dart';
import '../widgets/brand.dart';
import '../widgets/disclosure.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'about_update_section.dart';
import 'background_run_section.dart';

/// The app's Settings: appearance, background running, app updates, and who
/// made it, which tunnel library it stands on, and what it is not.
final class AboutScreen extends StatelessWidget {
  /// Creates the page.
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final diagnostics = _diagnostics();
    final model = AppScope.of(context);
    final update = UpdateScope.maybeOf(context);
    final background = model.background;
    final themeMode = model.themeMode;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            TopBar(
              leading: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back_rounded, size: 22),
              ),
              title: l10n.settingsTitle,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  DshSpace.lg,
                  DshSpace.lg,
                  DshSpace.lg,
                  DshSpace.xxl,
                ),
                children: [
                  SectionLabel(l10n.appearanceTitle),
                  const SizedBox(height: DshSpace.xs),
                  Panel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DshSpace.md,
                    ),
                    borderRadius: DshRadius.control,
                    child: DetailRows(
                      rows: [
                        for (final option in _AppearanceOption.values)
                          _AppearanceRow(
                            label: option.label(l10n),
                            selected: option.mode == themeMode,
                            onTap: () =>
                                unawaited(model.setThemeMode(option.mode)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: DshSpace.xxl),
                  // A device preference, not a per-deployment one: the one
                  // switch that decides whether a local DSH may outlive the
                  // app belongs with the app's own settings.
                  if (background != null)
                    BackgroundRunSection(controller: background),
                  if (update != null) AboutUpdateSection(controller: update),
                  const SizedBox(height: DshSpace.xxl),
                  SectionLabel(l10n.aboutTitle),
                  const SizedBox(height: DshSpace.md),
                  Center(child: WhaleMark(size: 56, color: colors.ink)),
                  const SizedBox(height: DshSpace.md),
                  Text(
                    l10n.appName,
                    textAlign: TextAlign.center,
                    style: textTheme.displayMedium,
                  ),
                  const SizedBox(height: DshSpace.xxs),
                  Text(
                    l10n.aboutVersion(appVersion),
                    textAlign: TextAlign.center,
                    style: DshType.mono(size: 12, color: colors.inkMuted),
                  ),
                  const SizedBox(height: DshSpace.lg),
                  Text(
                    l10n.appTagline,
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: DshSpace.xl),
                  Disclosure(
                    key: const ValueKey('about-details'),
                    title: l10n.details,
                    caption: l10n.aboutDiagnostics,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Panel(
                          padding: const EdgeInsets.symmetric(
                            horizontal: DshSpace.md,
                            vertical: DshSpace.xxs,
                          ),
                          borderRadius: DshRadius.control,
                          child: DetailRow(
                            label: l10n.aboutDiagnostics,
                            value: diagnostics == null
                                ? tunnelLibraryNote
                                : '$tunnelLibraryNote · $diagnostics',
                            mono: true,
                          ),
                        ),
                        const SizedBox(height: DshSpace.sm),
                        Text(l10n.aboutBuiltOn, style: textTheme.bodySmall),
                      ],
                    ),
                  ),
                  const SizedBox(height: DshSpace.md),
                  _LinkRow(
                    icon: Icons.public_rounded,
                    label: l10n.aboutProject,
                    detail: projectUrl,
                    onTap: () => openInSystemBrowser(Uri.parse(projectUrl)),
                  ),
                  const SizedBox(height: DshSpace.xs),
                  _LinkRow(
                    icon: Icons.description_outlined,
                    label: l10n.aboutLicenses,
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: l10n.appName,
                      applicationVersion: appVersion,
                    ),
                  ),
                  const SizedBox(height: DshSpace.xxl),
                  Text(
                    l10n.aboutDisclaimer,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The native library's ABI and Go version, or null when it cannot be read
  /// on this build.
  static String? _diagnostics() {
    try {
      final info = Tailcat.buildInfo;
      final go = info.goVersion;
      return go == null
          ? 'ABI ${info.abiVersion}'
          : 'ABI ${info.abiVersion} · $go';
    } on Object {
      return null;
    }
  }
}

/// The three appearance choices, in the order they are shown.
enum _AppearanceOption {
  system(ThemeMode.system),
  light(ThemeMode.light),
  dark(ThemeMode.dark);

  const _AppearanceOption(this.mode);

  final ThemeMode mode;

  String label(AppLocalizations l10n) => switch (this) {
    _AppearanceOption.system => l10n.appearanceSystem,
    _AppearanceOption.light => l10n.appearanceLight,
    _AppearanceOption.dark => l10n.appearanceDark,
  };
}

final class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DshSpace.sm + 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: textTheme.bodyMedium?.copyWith(
                  color: selected ? colors.ink : colors.inkSecondary,
                ),
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 18, color: colors.accent)
            else
              const SizedBox(width: 18),
          ],
        ),
      ),
    );
  }
}

final class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DshRadius.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.xs,
          vertical: DshSpace.sm,
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.inkSecondary),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodyMedium),
                  if (detail != null)
                    Text(
                      detail!,
                      style: DshType.mono(size: 11, color: colors.inkMuted),
                    ),
                ],
              ),
            ),
            Icon(Icons.north_east_rounded, size: 16, color: colors.inkMuted),
          ],
        ),
      ),
    );
  }
}
