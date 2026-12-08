// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart' hide formatBytes;
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/local_controller.dart';
import '../../local/runtime.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../browser/browser_screen.dart';
import '../widgets/controls.dart';
import '../widgets/disclosure.dart';
import '../widgets/empty_state.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'local_env_screen.dart';
import 'local_format.dart';
import 'local_logs_screen.dart';
import 'local_setup_screen.dart';
import 'local_widgets.dart';
import 'sandbox_files_screen.dart';

/// The instrument for the one local deployment: the phase and its actions, the
/// runtime facts, DSH updates, the way into the sandbox, and removing it.
final class LocalManagementScreen extends StatefulWidget {
  /// Creates the screen.
  const LocalManagementScreen({super.key, required this.assistant});

  /// The local assistant being managed.
  final DshAssistant assistant;

  @override
  State<LocalManagementScreen> createState() => _LocalManagementScreenState();
}

final class _LocalManagementScreenState extends State<LocalManagementScreen> {
  bool _checkingUpdate = false;
  bool _updating = false;
  bool _installingOffice = false;
  bool _removing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prime());
    });
  }

  Future<void> _prime() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    if (!controller.busy) await controller.refresh();
    if (!mounted) return;
    if (controller.installed && !controller.busy) {
      await _checkForUpdates();
    }
  }

  Future<void> _refresh() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    await controller.refresh();
    if (!mounted) return;
    if (controller.installed) await _checkForUpdates();
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    setState(() => _checkingUpdate = true);
    await controller.checkUpdate();
    if (mounted) setState(() => _checkingUpdate = false);
  }

  Future<void> _update() async {
    final controller = AppScope.read(context).local;
    if (controller == null || _updating) return;
    setState(() => _updating = true);
    await controller.updateDsh();
    if (mounted) setState(() => _updating = false);
  }

  Future<void> _installOffice() async {
    final controller = AppScope.read(context).local;
    if (controller == null || _installingOffice) return;
    setState(() => _installingOffice = true);
    await controller.installOffice();
    if (mounted) setState(() => _installingOffice = false);
  }

  Future<void> _retry(LocalController controller) async {
    final code = (controller.errorCode ?? '').toLowerCase();
    try {
      if (code == 'dsh_exited' || code.contains('start')) {
        // The environment is intact; retrying the boot is the honest next
        // step, not reinstalling DSH over it.
        await controller.start();
      } else if (code.contains('update')) {
        // A failed update leaves the environment in place; re-read it and try
        // the npm step again.
        await controller.refresh();
        if (controller.installed) await controller.updateDsh();
      } else if (controller.installed) {
        await controller.refresh();
      } else {
        await AppScope.read(context).installLocal();
      }
    } on Object {
      // The failed phase carries the sentence; the build shows it.
    }
  }

  Future<void> _openHarness(DshAssistant current) async {
    final model = AppScope.read(context);
    final live = model.isOnline && model.sessionAssistant?.id == current.id;
    if (!live) await model.connect(current);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => BrowserScreen(assistant: current),
      ),
    );
  }

  Future<void> _restart() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    try {
      await controller.restart();
    } on Object {
      // The failed phase carries the sentence; the build shows it.
    }
  }

  Future<void> _stop() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    await controller.stop();
  }

  Future<void> _start() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    try {
      await controller.start();
    } on Object {
      // The failed phase carries the sentence; the build shows it.
    }
  }

  void _openSetup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => LocalSetupScreen(assistant: widget.assistant),
      ),
    );
  }

  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context);
    final controller = AppScope.read(context).local;
    if (controller == null || _removing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.removeDeploymentTitle),
        content: Text(l10n.removeDeploymentBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: DshColors.of(context).danger,
            ),
            child: Text(l10n.removeDeploymentConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    final model = AppScope.read(context);
    final current = model.book.byId(widget.assistant.id) ?? widget.assistant;
    await controller.removeDeployment();
    if (!mounted) return;
    if (controller.phase != LocalPhase.notInstalled) {
      setState(() => _removing = false);
      return;
    }
    await model.removeAssistant(current);
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final current = model.book.byId(widget.assistant.id) ?? widget.assistant;
    final controller = model.local;
    final busy =
        controller != null &&
        (controller.busy ||
            controller.phase == LocalPhase.installing ||
            controller.phase == LocalPhase.starting ||
            _updating ||
            _removing);
    return Scaffold(
      body: Column(
        children: [
          TopBar(
            leading: const LocalBackButton(),
            title: l10n.localManageTitle,
            showBorder: true,
            actions: [
              if (controller != null && !busy)
                MoreMenu(
                  items: [
                    if (controller.installed)
                      menuItem(
                        context,
                        value: 'restart',
                        icon: Icons.restart_alt_rounded,
                        label: l10n.localRestart,
                      ),
                    menuItem(
                      context,
                      value: 'reinstall',
                      icon: Icons.settings_backup_restore_rounded,
                      label: l10n.reinstall,
                    ),
                    menuItem(
                      context,
                      value: 'remove',
                      icon: Icons.delete_forever_outlined,
                      label: l10n.removeDeployment,
                      destructive: true,
                    ),
                  ],
                  onSelected: (value) {
                    switch (value) {
                      case 'restart':
                        unawaited(_restart());
                      case 'reinstall':
                        _openSetup();
                      case 'remove':
                        unawaited(_remove());
                    }
                  },
                ),
            ],
          ),
          Expanded(
            child: _body(
              context,
              l10n,
              colors,
              model,
              current,
              controller,
              busy,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    AppModel model,
    DshAssistant current,
    LocalController? controller,
    bool busy,
  ) {
    if (controller == null) {
      return EmptyState(
        title: l10n.localUnsupportedTitle,
        body: l10n.localUnsupported,
        action: FilledButton(
          onPressed: _openSetup,
          child: Text(l10n.localSetup),
        ),
      );
    }
    if (controller.phase == LocalPhase.unsupported) {
      return EmptyState(
        title: l10n.localUnsupportedTitle,
        body: l10n.localUnsupported,
      );
    }
    final installed = controller.installed;
    // A failed install still has facts worth reading (the log says why), so
    // the details stay reachable even before the environment is usable.
    final hasFacts = installed || controller.phase == LocalPhase.failed;
    final server = controller.serverUri;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          DshSpace.lg,
          DshSpace.xs,
          DshSpace.lg,
          DshSpace.xxl,
        ),
        children: [
          _hero(context, l10n, colors, controller, current, busy),
          if (controller.phase == LocalPhase.installing) ...[
            const SizedBox(height: DshSpace.md),
            Panel(
              child: LocalStepList(
                steps: controller.steps,
                progress: controller.progress,
              ),
            ),
          ],
          if (controller.phase == LocalPhase.failed) ...[
            const SizedBox(height: DshSpace.md),
            LocalNotice(
              message: localErrorSentence(l10n, controller.errorCode),
              detail: controller.errorDetail,
              action: FilledButton(
                onPressed: busy ? null : () => unawaited(_retry(controller)),
                child: Text(l10n.localRetry),
              ),
            ),
          ],
          if (installed) ...[
            _updatesSection(context, l10n, colors, controller, busy),
            _filesSection(context, l10n, current),
          ],
          _startupSection(context, l10n, model, current, busy),
          if (installed)
            _officeSection(context, l10n, colors, controller, busy),
          if (hasFacts)
            Disclosure(
              key: const ValueKey('local-manage-advanced'),
              title: l10n.advanced,
              child: _advancedSection(
                context,
                l10n,
                colors,
                current,
                controller,
                busy,
              ),
            ),
          if (hasFacts)
            Disclosure(
              key: const ValueKey('local-manage-details'),
              title: l10n.details,
              caption: server == null ? null : '${server.host}:${server.port}',
              child: _detailsSection(
                context,
                l10n,
                colors,
                current,
                controller,
                busy,
              ),
            ),
        ],
      ),
    );
  }

  Widget _hero(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    LocalController controller,
    DshAssistant current,
    bool busy,
  ) {
    final installed = controller.installed;
    final running = controller.running;
    final starting = controller.phase == LocalPhase.starting;
    // While the server starts, its newest line is the honest detail under the
    // stage word: it says what the slow part is doing instead of leaving a
    // spinner to speak for it.
    final stageDetail = starting ? controller.startDetail : null;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LocalStatusDot(live: running),
              const SizedBox(width: DshSpace.xs),
              Expanded(
                child: Text(
                  starting
                      ? localStartStageWord(l10n, controller.startStage)
                      : phaseLabel(l10n, controller.phase),
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(color: phaseColor(colors, controller.phase)),
                ),
              ),
            ],
          ),
          if (stageDetail != null && stageDetail.trim().isNotEmpty) ...[
            const SizedBox(height: DshSpace.xxs),
            Text(
              stageDetail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DshType.mono(size: 11, color: colors.inkMuted),
            ),
          ],
          if (starting) ...[
            const SizedBox(height: DshSpace.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(DshRadius.pill),
              child: const LinearProgressIndicator(minHeight: 2),
            ),
          ],
          const SizedBox(height: DshSpace.md),
          LocalActionRow(
            children: [
              if (!installed)
                FilledButton(
                  onPressed: busy ? null : _openSetup,
                  child: Text(l10n.localSetup),
                )
              else ...[
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => unawaited(_openHarness(current)),
                  child: Text(l10n.openHarness),
                ),
                if (running)
                  OutlinedButton(
                    onPressed: busy ? null : () => unawaited(_stop()),
                    child: Text(l10n.localStop),
                  )
                else
                  OutlinedButton(
                    onPressed: busy ? null : () => unawaited(_start()),
                    child: Text(l10n.localStart),
                  ),
              ],
            ],
          ),
          if (!installed) ...[
            const SizedBox(height: DshSpace.sm),
            Text(
              l10n.localNotInstalledNote,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _runtimeSection(
    BuildContext context,
    AppLocalizations l10n,
    LocalController controller,
  ) {
    final versions = controller.versions;
    final probe = controller.probe;
    final config = controller.config;
    final server = controller.serverUri;
    final port = server != null
        ? '${server.port}'
        : (config.port == 0 ? l10n.localPortAutomatic : '${config.port}');
    final distro = _distroValue(controller);
    final rootfs = versions.rootfs ?? _distroValue(controller);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionRuntime),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: DetailRows(
            rows: [
              DetailRow(label: l10n.fieldDistro, value: distro),
              DetailRow(
                label: l10n.fieldArch,
                value: probe?.arch ?? versions.arch ?? l10n.notAvailable,
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldNode,
                value: versions.node ?? probe?.nodeVersion ?? l10n.notAvailable,
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldNpm,
                value: versions.npm ?? l10n.notAvailable,
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldDsh,
                value: versions.dsh ?? l10n.notAvailable,
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldPort,
                value: port,
                mono: config.port != 0 || server != null,
              ),
              DetailRow(
                label: l10n.fieldSandbox,
                value: probe?.sandboxPath ?? SandboxPaths.home,
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldDisk,
                value: formatBytes(probe?.diskBytes),
                mono: true,
              ),
              DetailRow(label: l10n.fieldRootfs, value: rootfs),
            ],
          ),
        ),
      ],
    );
  }

  Widget _updatesSection(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    LocalController controller,
    bool busy,
  ) {
    final versions = controller.versions;
    final latest = controller.latestDsh;
    final installed = versions.dsh;
    final updateAvailable = controller.updateAvailable;
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.inkMuted);
    final actionDisabled = busy || controller.busy || _updating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionUpdates),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      installed == null
                          ? l10n.notAvailable
                          : l10n.localInstalled(installed),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  if (updateAvailable && latest != null) ...[
                    const SizedBox(width: DshSpace.xs),
                    OutlinedButton(
                      onPressed: actionDisabled
                          ? null
                          : () => unawaited(_update()),
                      child: Text(
                        _updating ? l10n.localUpdating : l10n.localUpdate,
                      ),
                    ),
                  ],
                ],
              ),
              if (updateAvailable && latest != null) ...[
                const SizedBox(height: DshSpace.xxs),
                Text(l10n.localUpdateAvailable(latest), style: caption),
              ] else if (latest != null && installed != null) ...[
                const SizedBox(height: DshSpace.xxs),
                Text(l10n.localUpToDate, style: caption),
              ],
              if (_updating) ...[
                const SizedBox(height: DshSpace.sm),
                LocalStepList(
                  steps: controller.steps,
                  progress: controller.progress,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// The optional document preview engine: what a local deployment needs to
  /// show Word and PowerPoint files in the Harness sidebar.
  ///
  /// The action is full width and the state is a sentence, so the card reads
  /// the same in both languages and at any text size; a row of label and
  /// button would wrap badly on a narrow phone.
  Widget _officeSection(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    LocalController controller,
    bool busy,
  ) {
    final installed = controller.versions.officeInstalled;
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.inkMuted);
    final actionDisabled = busy || controller.busy || _installingOffice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.localDocTools),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                installed
                    ? l10n.localDocToolsInstalled
                    : l10n.localDocToolsMissing,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: DshSpace.xxs),
              Text(
                _installingOffice
                    ? l10n.localDocToolsInstalling
                    : l10n.localDocToolsHelp,
                style: caption,
              ),
              if (_installingOffice) ...[
                const SizedBox(height: DshSpace.sm),
                LocalStepList(
                  steps: controller.steps,
                  progress: controller.progress,
                ),
              ] else if (!installed) ...[
                const SizedBox(height: DshSpace.sm),
                OutlinedButton(
                  onPressed: actionDisabled
                      ? null
                      : () => unawaited(_installOffice()),
                  child: Text(l10n.localDocToolsInstall),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Editable things that only an advanced user needs: the environment
  /// variables and maintenance.
  Widget _advancedSection(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    DshAssistant current,
    LocalController controller,
    bool busy,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionMaintenance),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: Column(
            children: [
              _NavRow(
                icon: Icons.memory_rounded,
                label: l10n.localDistro,
                trailing: _distroValue(controller),
                onTap: _openSetup,
              ),
              const Hairline(),
              _NavRow(
                icon: Icons.tune_rounded,
                label: l10n.localEnv,
                trailing: '${controller.config.env.length}',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => LocalEnvScreen(assistant: current),
                  ),
                ),
              ),
              const Hairline(),
              // Restarting a partial install would erase its failure with a
              // different one; reinstall/install is the honest action there.
              if (controller.installed) ...[
                _NavRow(
                  icon: Icons.restart_alt_rounded,
                  label: l10n.localRestart,
                  onTap: () => unawaited(_restart()),
                ),
                const Hairline(),
              ],
              _NavRow(
                icon: Icons.settings_backup_restore_rounded,
                label: l10n.reinstall,
                onTap: _openSetup,
              ),
            ],
          ),
        ),
        const SizedBox(height: DshSpace.sm),
        OutlinedButton(
          onPressed: busy ? null : () => unawaited(_remove()),
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.danger,
            side: BorderSide(color: colors.danger.withValues(alpha: 0.5)),
          ),
          child: Text(l10n.removeDeployment),
        ),
      ],
    );
  }

  /// Read-only facts: versions, paths, disk, the server log and the update
  /// check that keeps the visible section honest.
  Widget _detailsSection(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
    DshAssistant current,
    LocalController controller,
    bool busy,
  ) {
    final latest = controller.latestDsh;
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.inkMuted);
    final checkFailed = (controller.errorCode ?? '').toLowerCase().contains(
      'update_check',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _runtimeSection(context, l10n, controller),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: _NavRow(
            icon: Icons.article_outlined,
            label: l10n.localLogs,
            trailing: '${controller.logs.length}',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => LocalLogsScreen(assistant: current),
              ),
            ),
          ),
        ),
        if (latest != null) ...[
          const SizedBox(height: DshSpace.sm),
          Text(l10n.localLatest(latest), style: caption),
        ],
        if (checkFailed) ...[
          const SizedBox(height: DshSpace.sm),
          LocalNotice(
            message: l10n.localErrorUpdateCheck,
            detail: controller.errorDetail,
            danger: false,
          ),
        ],
        if (controller.installed) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: busy || controller.busy || _checkingUpdate
                  ? null
                  : () => unawaited(_checkForUpdates()),
              child: Text(l10n.localCheckUpdates),
            ),
          ),
          if (_checkingUpdate)
            ClipRRect(
              borderRadius: BorderRadius.circular(DshRadius.pill),
              child: const LinearProgressIndicator(minHeight: 1.5),
            ),
        ],
      ],
    );
  }

  Widget _filesSection(
    BuildContext context,
    AppLocalizations l10n,
    DshAssistant current,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionFiles),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: _NavRow(
            icon: Icons.folder_outlined,
            label: l10n.localFiles,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => SandboxFilesScreen(assistant: current),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _startupSection(
    BuildContext context,
    AppLocalizations l10n,
    AppModel model,
    DshAssistant current,
    bool busy,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionStartup),
        Panel(
          child: SettingSwitchRow(
            title: l10n.autoOpen,
            caption: l10n.autoOpenHelp,
            value: current.autoOpen,
            onChanged: busy
                ? null
                : (open) => unawaited(model.setAutoOpen(current, open: open)),
          ),
        ),
      ],
    );
  }

  static String _distroValue(LocalController controller) {
    final label =
        controller.probe?.distroLabel ??
        controller.versions.rootfs ??
        (controller.config.distroId.isEmpty ||
                controller.config.distroId == 'host'
            ? null
            : controller.config.distroId);
    return label ?? controller.platformLabel;
  }
}

final class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DshSpace.sm + 2),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.inkSecondary),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
            ),
            if (trailing != null) ...[
              const SizedBox(width: DshSpace.xs),
              Text(
                trailing!,
                style: DshType.mono(size: 11, color: colors.inkMuted),
              ),
            ],
            const SizedBox(width: DshSpace.xxs),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.inkMuted),
          ],
        ),
      ),
    );
  }
}
