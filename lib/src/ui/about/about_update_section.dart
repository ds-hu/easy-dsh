// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart' show formatBytes;
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';
import '../../update/github_release.dart';
import '../../update/update_controller.dart';
import '../../update/update_platform.dart';
import '../widgets/surface.dart';

/// The app-update group on the About page.
///
/// Renders whatever [controller] reports and sends intents back to it; the page
/// never calls a network or a platform channel itself, so checking, downloading,
/// installing and every failure are one state machine with one set of widgets.
final class AboutUpdateSection extends StatelessWidget {
  /// Creates the group.
  const AboutUpdateSection({super.key, required this.controller});

  /// The update state machine to render and drive.
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.aboutUpdatesTitle),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.aboutVersion(controller.installedVersion),
                style: DshType.mono(size: 11.5, color: colors.inkMuted),
              ),
              const SizedBox(height: DshSpace.sm),
              ..._status(l10n, colors, textTheme),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _status(
    AppLocalizations l10n,
    DshColors colors,
    TextTheme textTheme,
  ) => switch (controller.status) {
    UpdateStatus.idle => [_checkButton(l10n)],
    UpdateStatus.checking => [
      _busyLine(l10n.aboutUpdateChecking, colors, textTheme),
    ],
    UpdateStatus.upToDate => [
      Text(
        l10n.aboutUpdateUpToDate,
        style: textTheme.bodyMedium?.copyWith(color: colors.inkSecondary),
      ),
      const SizedBox(height: DshSpace.xxs),
      _checkButton(l10n),
    ],
    UpdateStatus.error => [
      Text(
        _checkFailureSentence(l10n, controller.checkFailure),
        style: textTheme.bodyMedium?.copyWith(color: colors.danger),
      ),
      const SizedBox(height: DshSpace.xxs),
      _checkButton(l10n),
    ],
    UpdateStatus.available => _available(l10n, colors, textTheme),
  };

  List<Widget> _available(
    AppLocalizations l10n,
    DshColors colors,
    TextTheme textTheme,
  ) {
    final release = controller.release;
    final candidate = controller.candidate;
    final notes = release == null ? '' : releaseNotesSummary(release.notes);
    final children = <Widget>[
      Text(
        l10n.aboutUpdateAvailable(release?.versionLabel ?? ''),
        style: textTheme.bodyMedium?.copyWith(color: colors.ink),
      ),
      if (notes.isNotEmpty) ...[
        const SizedBox(height: DshSpace.xs),
        Text(
          notes,
          style: textTheme.bodySmall?.copyWith(
            color: colors.inkMuted,
            height: 1.45,
          ),
        ),
      ],
      const SizedBox(height: DshSpace.sm),
    ];
    if (!controller.isAndroid) {
      children.add(_openPageButton(l10n));
    } else if (candidate == null) {
      children.add(
        Text(
          l10n.aboutUpdateNoAsset,
          style: textTheme.bodySmall?.copyWith(color: colors.inkSecondary),
        ),
      );
      children.add(const SizedBox(height: DshSpace.xs));
      children.add(_openPageButton(l10n));
    } else {
      children.addAll(_apkActions(l10n, colors, textTheme));
    }
    if (controller.downloadedFile == null && !controller.downloading) {
      children.add(_checkButton(l10n));
    }
    return children;
  }

  List<Widget> _apkActions(
    AppLocalizations l10n,
    DshColors colors,
    TextTheme textTheme,
  ) {
    final children = <Widget>[];
    if (controller.downloading) {
      final progress = controller.progress;
      final total = controller.total;
      children.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(DshRadius.pill),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 2,
            backgroundColor: colors.hairline,
            color: colors.accent,
          ),
        ),
      );
      children.add(const SizedBox(height: DshSpace.xs));
      children.add(
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.aboutUpdateDownloading,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.inkSecondary,
                ),
              ),
            ),
            if (total != null)
              Text(
                l10n.aboutUpdateProgress(
                  formatBytes(controller.received),
                  formatBytes(total),
                ),
                style: DshType.mono(size: 11, color: colors.inkMuted),
              ),
          ],
        ),
      );
    } else if (controller.downloadedFile != null) {
      if (controller.installing) {
        children.add(_busyLine(l10n.aboutUpdateInstalling, colors, textTheme));
      } else {
        children.add(
          FilledButton(
            onPressed: () => unawaited(controller.install()),
            child: Text(l10n.aboutUpdateInstall),
          ),
        );
      }
      final installResult = controller.installResult;
      if (installResult != null) {
        children.add(const SizedBox(height: DshSpace.xs));
        final failure = installResult.failure;
        if (failure == null) {
          children.add(
            Text(
              l10n.aboutUpdateInstallOpened,
              style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
            ),
          );
        } else {
          children.add(
            Text(
              _installFailureSentence(l10n, failure),
              style: textTheme.bodySmall?.copyWith(color: colors.danger),
            ),
          );
          final detail = installResult.detail;
          if (detail != null && detail.trim().isNotEmpty) {
            children.add(
              Text(
                detail,
                style: DshType.mono(size: 10.5, color: colors.inkMuted),
              ),
            );
          }
          if (failure == UpdateInstallFailure.permissionDenied) {
            // Android 8+ needs the per-app "install unknown apps" toggle; the
            // settings page is one tap away instead of a scavenger hunt.
            children.add(const SizedBox(height: DshSpace.xs));
            children.add(
              OutlinedButton(
                onPressed: () => unawaited(controller.openInstallSettings()),
                child: Text(l10n.aboutUpdateOpenSettings),
              ),
            );
          }
          if (failure == UpdateInstallFailure.fileMissing) {
            // The cache was cleared between the download and the hand-off; the
            // same button that produced the file produces it again.
            children.add(const SizedBox(height: DshSpace.xs));
            children.add(
              FilledButton(
                onPressed: () => unawaited(controller.download()),
                child: Text(l10n.aboutUpdateDownload),
              ),
            );
          } else if (failure == UpdateInstallFailure.signatureMismatch ||
              failure == UpdateInstallFailure.noInstaller ||
              failure == UpdateInstallFailure.unsupported) {
            // These are answered by installing the release by hand: after the
            // old app is uninstalled, or when this build has no installer.
            children.add(const SizedBox(height: DshSpace.xs));
            children.add(_openPageButton(l10n));
          }
        }
      }
    } else {
      children.add(
        FilledButton(
          onPressed: () => unawaited(controller.download()),
          child: Text(l10n.aboutUpdateDownload),
        ),
      );
    }
    if (controller.downloadFailure != null) {
      children.add(const SizedBox(height: DshSpace.xs));
      children.add(
        Text(
          l10n.aboutUpdateDownloadFailed,
          style: textTheme.bodySmall?.copyWith(color: colors.danger),
        ),
      );
    }
    return children;
  }

  Widget _busyLine(String message, DshColors colors, TextTheme textTheme) {
    return Row(
      children: [
        const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 1.6),
        ),
        const SizedBox(width: DshSpace.sm),
        Expanded(
          child: Text(
            message,
            style: textTheme.bodyMedium?.copyWith(color: colors.inkSecondary),
          ),
        ),
      ],
    );
  }

  Widget _checkButton(AppLocalizations l10n) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () => unawaited(controller.check()),
        child: Text(l10n.aboutUpdateCheck),
      ),
    );
  }

  Widget _openPageButton(AppLocalizations l10n) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(
        onPressed: () => unawaited(controller.openReleasePage()),
        child: Text(l10n.aboutUpdateOpenPage),
      ),
    );
  }

  String _checkFailureSentence(AppLocalizations l10n, UpdateFailure? failure) =>
      switch (failure) {
        UpdateFailure.unreadable => l10n.aboutUpdateUnreadable,
        UpdateFailure.network ||
        UpdateFailure.download ||
        null => l10n.aboutUpdateCheckFailed,
      };

  String _installFailureSentence(
    AppLocalizations l10n,
    UpdateInstallFailure failure,
  ) => switch (failure) {
    UpdateInstallFailure.permissionDenied => l10n.aboutUpdateInstallPermission,
    UpdateInstallFailure.signatureMismatch => l10n.aboutUpdateInstallSignature,
    UpdateInstallFailure.fileMissing => l10n.aboutUpdateInstallMissing,
    UpdateInstallFailure.noInstaller => l10n.aboutUpdateInstallNoInstaller,
    UpdateInstallFailure.unsupported => l10n.aboutUpdateInstallUnsupported,
    UpdateInstallFailure.failed => l10n.aboutUpdateInstallFailed,
  };
}
