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
import '../../update/update_scope.dart';
import '../about/update_texts.dart';
import '../widgets/release_notes.dart';

/// Opens the launch update prompt over the home screen.
///
/// The launch check runs once per app run; when it finds a newer release the
/// prompt offers the choices the inline About section cannot (update now, open
/// the release page, skip this release, ask later). One prompt per run: closing
/// it counts as Later, the update stays available on the Settings page.
final class UpdatePromptHost extends StatefulWidget {
  /// Creates the host around [child].
  const UpdatePromptHost({super.key, required this.child});

  /// The home screen the prompt opens over.
  final Widget child;

  @override
  State<UpdatePromptHost> createState() => _UpdatePromptHostState();
}

final class _UpdatePromptHostState extends State<UpdatePromptHost> {
  bool _asked = false;
  bool _scheduled = false;

  @override
  Widget build(BuildContext context) {
    final update = UpdateScope.maybeOf(context);
    if (update != null && !_asked && !_scheduled && update.promptPending) {
      _scheduled = true;
      // Wait for the Navigator to exist and the first route to be on top, so
      // the dialog is not pushed under the assistant the launch opens.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_ask(update));
      });
    }
    return widget.child;
  }

  Future<void> _ask(UpdateController update) async {
    _scheduled = false;
    if (!mounted || _asked || !update.promptPending) return;
    _asked = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => UpdatePromptDialog(controller: update),
    );
  }
}

/// The launch update dialog: release notes, then the update flow inline.
///
/// Every state comes from the [UpdateController] it listens to, so the dialog
/// and the Settings page show the same download, installer hand-off and failures
/// instead of two implementations that can disagree.
final class UpdatePromptDialog extends StatefulWidget {
  /// Creates the dialog over [controller].
  const UpdatePromptDialog({super.key, required this.controller});

  /// The update state machine to drive and render.
  final UpdateController controller;

  @override
  State<UpdatePromptDialog> createState() => _UpdatePromptDialogState();
}

final class _UpdatePromptDialogState extends State<UpdatePromptDialog> {
  late final UpdateController _update = widget.controller;
  bool _installRequested = false;

  @override
  void initState() {
    super.initState();
    _update.addListener(_onChanged);
  }

  @override
  void dispose() {
    _update.removeListener(_onChanged);
    super.dispose();
  }

  /// Mirrors the controller, and hands a finished download to the installer
  /// once: the user chose "Update now", so this flow continues to the system
  /// prompt without another tap.
  void _onChanged() {
    if (!mounted) return;
    if (!_installRequested &&
        _update.downloadedFile != null &&
        !_update.downloading &&
        !_update.installing &&
        _update.installResult == null) {
      _installRequested = true;
      unawaited(_update.install());
    }
    setState(() {});
  }

  void _close() => Navigator.of(context).pop();

  void _later() {
    _update.later();
    _close();
  }

  void _skip() {
    unawaited(_update.skipRelease());
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final release = _update.release;
    final version = release?.versionLabel ?? '';
    return AlertDialog(
      title: Text(l10n.aboutUpdateAvailable(version)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _content(l10n, colors, release),
        ),
      ),
      actions: _actions(l10n),
    );
  }

  List<Widget> _content(
    AppLocalizations l10n,
    DshColors colors,
    GitHubRelease? release,
  ) {
    if (_update.downloading) {
      final progress = _update.progress;
      final total = _update.total;
      return [
        Text(
          l10n.aboutUpdateDownloading,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: DshSpace.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(DshRadius.pill),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 3,
            backgroundColor: colors.hairline,
            color: colors.accent,
          ),
        ),
        if (total != null) ...[
          const SizedBox(height: DshSpace.xxs),
          Text(
            l10n.aboutUpdateProgress(
              formatBytes(_update.received),
              formatBytes(total),
            ),
            style: DshType.mono(size: 11, color: colors.inkMuted),
          ),
        ],
      ];
    }
    if (_update.installing) {
      return [
        Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            ),
            const SizedBox(width: DshSpace.sm),
            Expanded(child: Text(l10n.aboutUpdateInstalling)),
          ],
        ),
      ];
    }
    final installResult = _update.installResult;
    if (installResult != null) {
      final failure = installResult.failure;
      final detail = installResult.detail;
      return [
        Text(
          failure == null
              ? l10n.aboutUpdateInstallOpened
              : updateInstallFailureSentence(l10n, failure),
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: failure == null ? null : colors.danger),
        ),
        if (failure != null && detail != null && detail.trim().isNotEmpty) ...[
          const SizedBox(height: DshSpace.xs),
          Text(detail, style: DshType.mono(size: 10.5, color: colors.inkMuted)),
        ],
      ];
    }
    if (_update.downloadFailure != null) {
      return [
        Text(
          l10n.aboutUpdateDownloadFailed,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: colors.danger),
        ),
      ];
    }
    // The dialog's content is already a SingleChildScrollView, so the full
    // notes can be shown: truncating the Markdown would break its constructs.
    final children = <Widget>[];
    if (release != null && release.notes.trim().isNotEmpty) {
      children.add(ReleaseNotes(markdown: release.notes));
    }
    if (_update.candidate == null) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: DshSpace.xs));
      }
      children.add(
        Text(
          l10n.aboutUpdateNoAsset,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.inkSecondary),
        ),
      );
    }
    return children;
  }

  List<Widget> _actions(AppLocalizations l10n) {
    if (_update.downloading) {
      // The download continues in the background if the dialog is dismissed,
      // so a slow network cannot trap the user in the dialog.
      return [TextButton(onPressed: _later, child: Text(l10n.later))];
    }
    if (_update.installing) return const <Widget>[];
    final failure = _update.installResult?.failure;
    if (failure != null) return _installFailureActions(l10n, failure);
    if (_update.installResult != null) {
      // The installer took the APK; the dialog's work is done.
      return [TextButton(onPressed: _close, child: Text(l10n.close))];
    }
    if (_update.downloadedFile != null) {
      return [TextButton(onPressed: _close, child: Text(l10n.close))];
    }
    if (_update.downloadFailure != null) {
      return [
        TextButton(onPressed: _close, child: Text(l10n.close)),
        FilledButton(
          onPressed: () => unawaited(_update.download()),
          child: Text(l10n.retry),
        ),
      ];
    }
    final actions = <Widget>[
      TextButton(onPressed: _skip, child: Text(l10n.updateDialogSkip)),
      TextButton(
        onPressed: () => unawaited(_update.openReleasePage()),
        child: Text(l10n.aboutUpdateOpenPage),
      ),
      TextButton(onPressed: _later, child: Text(l10n.later)),
    ];
    if (_update.candidate != null) {
      actions.add(
        FilledButton(
          onPressed: () => unawaited(_update.download()),
          child: Text(l10n.updateDialogUpdateNow),
        ),
      );
    }
    return actions;
  }

  List<Widget> _installFailureActions(
    AppLocalizations l10n,
    UpdateInstallFailure failure,
  ) {
    final retry = switch (failure) {
      UpdateInstallFailure.permissionDenied => OutlinedButton(
        onPressed: () => unawaited(_update.openInstallSettings()),
        child: Text(l10n.aboutUpdateOpenSettings),
      ),
      UpdateInstallFailure.fileMissing => FilledButton(
        onPressed: () => unawaited(_update.download()),
        child: Text(l10n.aboutUpdateDownload),
      ),
      UpdateInstallFailure.signatureMismatch ||
      UpdateInstallFailure.noInstaller ||
      UpdateInstallFailure.unsupported => OutlinedButton(
        onPressed: () => unawaited(_update.openReleasePage()),
        child: Text(l10n.aboutUpdateOpenPage),
      ),
      UpdateInstallFailure.failed => FilledButton(
        onPressed: () => unawaited(_update.install()),
        child: Text(l10n.retry),
      ),
    };
    return [TextButton(onPressed: _close, child: Text(l10n.close)), retry];
  }
}
