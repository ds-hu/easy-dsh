// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:libtailcat/libtailcat.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../platform/link_opener.dart';
import '../../theme/tokens.dart';
import '../../version.dart';
import '../widgets/brand.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';

/// Who made this, which tunnel library it stands on, and what it is not.
final class AboutScreen extends StatelessWidget {
  /// Creates the page.
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final diagnostics = _diagnostics();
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
              title: l10n.aboutTitle,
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
                  Center(child: WhaleMark(size: 64, color: colors.ink)),
                  const SizedBox(height: DshSpace.lg),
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
                  const SizedBox(height: DshSpace.xxl),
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
