// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../assistants/local_status.dart';
import '../browser/browser_screen.dart';
import '../format.dart';
import '../local/local_management_screen.dart';
import '../local/local_setup_screen.dart';
import '../widgets/controls.dart';
import '../widgets/disclosure.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'direct_connection_section.dart';
import 'failure_note.dart';
import 'instrument.dart';
import 'plugin_sections.dart';
import 'startup_section.dart';

/// The instrument for one assistant: the wire, what reaches it, the facts of
/// its mode, the one startup switch, and the actions that own its life.
final class AssistantDetailView extends StatelessWidget {
  /// Creates the view.
  const AssistantDetailView({
    super.key,
    required this.assistant,
    this.embedded = false,
  });

  /// The assistant to show; the view re-reads it from the book so a rename or
  /// a switch change is reflected without rebuilding the route.
  final DshAssistant assistant;

  /// Whether the view lives in the two-pane layout rather than on its own
  /// route.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final current = model.book.byId(assistant.id) ?? assistant;
    final live = model.sessionAssistant?.id == current.id;
    final status = live
        ? model.status
        : const SessionStatus(phase: SessionPhase.idle);
    final samples = live ? model.latencyHistory : const <Duration>[];
    return Column(
      children: [
        TopBar(
          leading: embedded
              ? null
              : IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_rounded, size: 22),
                ),
          title: current.label,
          subtitle: _subtitle(l10n, model, current),
          showBorder: embedded,
          actions: [
            MoreMenu(
              onSelected: (value) => _onMenu(context, model, current, value),
              items: [
                menuItem(
                  context,
                  value: 'rename',
                  icon: Icons.edit_outlined,
                  label: l10n.rename,
                ),
                if (live && status.isOnline)
                  menuItem(
                    context,
                    value: 'external',
                    icon: Icons.open_in_browser_rounded,
                    label: l10n.browserOpenExternal,
                  ),
                menuItem(
                  context,
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: l10n.delete,
                  destructive: true,
                ),
              ],
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.lg,
              0,
              DshSpace.lg,
              DshSpace.xxl,
            ),
            children: [
              const SizedBox(height: DshSpace.xs),
              ..._body(context, model, l10n, current, live, status, samples),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _body(
    BuildContext context,
    AppModel model,
    AppLocalizations l10n,
    DshAssistant current,
    bool live,
    SessionStatus status,
    List<Duration> samples,
  ) {
    final children = <Widget>[
      switch (current.kind) {
        AssistantKind.plugin => PluginInstrument(
          status: status,
          live: live,
          samples: samples,
          relayPing: live ? model.relayPing : null,
        ),
        AssistantKind.direct => DirectInstrument(
          status: status,
          live: live,
          samples: samples,
          origin: current.direct!.origin,
        ),
        AssistantKind.local => LocalInstrument(
          controller: model.local,
          status: status,
          live: live,
        ),
      },
      const SizedBox(height: DshSpace.md),
      if (current.kind == AssistantKind.local)
        _LocalActions(assistant: current, live: live, status: status)
      else
        _Actions(assistant: current, live: live, status: status),
      if (live && status.phase == SessionPhase.failed) ...[
        const SizedBox(height: DshSpace.md),
        FailureNote(
          status: status,
          hint: current.kind == AssistantKind.direct
              ? l10n.directServerHelp
              : status.failure == SessionFailure.localNotInstalled
              ? l10n.localNotInstalledNote
              : null,
        ),
      ],
      if (current.kind == AssistantKind.plugin)
        Disclosure(
          key: const ValueKey('assistant-details'),
          title: l10n.details,
          caption: l10n.sectionKey,
          child: PluginSections(
            assistant: current,
            info: model.addressInfoFor(current),
            status: status,
            live: live,
          ),
        )
      else if (current.kind == AssistantKind.direct)
        Disclosure(
          key: const ValueKey('assistant-details'),
          title: l10n.details,
          caption: l10n.sectionConnection,
          child: DirectConnectionSection(assistant: current),
        )
      else
        _LocalEnvironmentSection(assistant: current),
      StartupSection(assistant: current),
    ];
    return children;
  }

  static String _subtitle(
    AppLocalizations l10n,
    AppModel model,
    DshAssistant current,
  ) => switch (current.kind) {
    AssistantKind.plugin || AssistantKind.direct =>
      current.addressLabel.isEmpty ? '' : shortAddress(current.addressLabel),
    AssistantKind.local => localStatusWord(l10n, model.local?.phase),
  };

  Future<void> _onMenu(
    BuildContext context,
    AppModel model,
    DshAssistant current,
    String value,
  ) async {
    switch (value) {
      case 'rename':
        final label = await showDialog<String>(
          context: context,
          builder: (context) => _RenameDialog(initial: current.label),
        );
        if (label == null) return;
        await model.renameAssistant(current, label);
      case 'external':
        final opened = await model.openExternally();
        if (!opened && context.mounted) {
          showToast(context, AppLocalizations.of(context).browserOpenFailed);
        }
      case 'delete':
        final l10n = AppLocalizations.of(context);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.deleteTitle),
            content: Text(l10n.deleteBody),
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
                child: Text(l10n.deleteConfirm),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await model.removeAssistant(current);
        if (!embedded && context.mounted) Navigator.of(context).pop();
    }
  }
}

/// The actions of a remote assistant, one row that follows the session phase.
final class _Actions extends StatelessWidget {
  const _Actions({
    required this.assistant,
    required this.live,
    required this.status,
  });

  final DshAssistant assistant;
  final bool live;
  final SessionStatus status;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final phase = live ? status.phase : SessionPhase.idle;
    switch (phase) {
      case SessionPhase.idle:
        return FilledButton(
          onPressed: model.busy ? null : () => model.connect(assistant),
          child: Text(l10n.connect),
        );
      case SessionPhase.connecting:
      case SessionPhase.stopping:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: DshSpace.sm),
                    Text(statusWord(l10n, phase)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: model.disconnect,
              child: Text(l10n.cancel),
            ),
          ],
        );
      case SessionPhase.online:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (context) => BrowserScreen(assistant: assistant),
                  ),
                ),
                child: Text(l10n.openHarness),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: model.disconnect,
              child: Text(l10n.disconnect),
            ),
          ],
        );
      case SessionPhase.failed:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: model.busy ? null : model.retry,
                child: Text(l10n.retry),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: model.disconnect,
              child: Text(l10n.disconnect),
            ),
          ],
        );
    }
  }
}

/// The actions of the local deployment: the session ones while connected,
/// otherwise the environment's own start/stop and the setup prompt.
final class _LocalActions extends StatelessWidget {
  const _LocalActions({
    required this.assistant,
    required this.live,
    required this.status,
  });

  final DshAssistant assistant;
  final bool live;
  final SessionStatus status;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = model.local;
    final installed = controller?.installed ?? false;
    final running = controller?.running ?? false;
    if (live) {
      switch (status.phase) {
        case SessionPhase.connecting:
        case SessionPhase.stopping:
          return Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: null,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: DshSpace.sm),
                      Text(statusWord(l10n, status.phase)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: DshSpace.xs),
              OutlinedButton(
                onPressed: model.disconnect,
                child: Text(l10n.cancel),
              ),
            ],
          );
        case SessionPhase.online:
          return Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (context) => BrowserScreen(assistant: assistant),
                    ),
                  ),
                  child: Text(l10n.openHarness),
                ),
              ),
              const SizedBox(width: DshSpace.xs),
              OutlinedButton(
                onPressed: model.disconnect,
                child: Text(l10n.disconnect),
              ),
            ],
          );
        case SessionPhase.failed:
          final setup = status.failure == SessionFailure.localNotInstalled;
          return Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: setup
                      ? () => _pushSetup(context, assistant)
                      : () => unawaited(model.retry()),
                  child: Text(setup ? l10n.localSetup : l10n.retry),
                ),
              ),
              const SizedBox(width: DshSpace.xs),
              OutlinedButton(
                onPressed: model.disconnect,
                child: Text(l10n.disconnect),
              ),
            ],
          );
        case SessionPhase.idle:
          break;
      }
    }
    if (!installed) return const SizedBox.shrink();
    if (running) {
      return Row(
        children: [
          Expanded(
            child: FilledButton(
              onPressed: () => _connectAndOpen(context, model, assistant),
              child: Text(l10n.openHarness),
            ),
          ),
          const SizedBox(width: DshSpace.xs),
          OutlinedButton(
            onPressed: () => unawaited(controller!.stop()),
            child: Text(l10n.localStop),
          ),
        ],
      );
    }
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: () => unawaited(controller!.start()),
        child: Text(l10n.localStart),
      ),
    );
  }

  static void _pushSetup(BuildContext context, DshAssistant assistant) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => LocalSetupScreen(assistant: assistant),
      ),
    );
  }

  static Future<void> _connectAndOpen(
    BuildContext context,
    AppModel model,
    DshAssistant assistant,
  ) async {
    await model.connect(assistant);
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => BrowserScreen(assistant: assistant),
      ),
    );
  }
}

/// The environment half of the local assistant: the install prompt while it is
/// not deployed, and the door to the management screen that owns everything.
final class _LocalEnvironmentSection extends StatelessWidget {
  const _LocalEnvironmentSection({required this.assistant});

  final DshAssistant assistant;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final controller = model.local;
    final installed = controller?.installed ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.localEnvironment),
        if (!installed) ...[
          Panel(
            borderRadius: DshRadius.control,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.localNotInstalledNote,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.inkSecondary),
                ),
                const SizedBox(height: DshSpace.md),
                FilledButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (context) =>
                          LocalSetupScreen(assistant: assistant),
                    ),
                  ),
                  child: Text(l10n.localSetup),
                ),
              ],
            ),
          ),
          const SizedBox(height: DshSpace.xs),
        ],
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: DetailRow(
            label: l10n.manageLocal,
            value: localStatusWord(l10n, controller?.phase),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (context) =>
                    LocalManagementScreen(assistant: assistant),
              ),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colors.inkMuted,
            ),
          ),
        ),
      ],
    );
  }
}

final class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

final class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return AlertDialog(
      title: Text(l10n.renameTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        onSubmitted: (_) => _submit(),
        style: DshType.sans(size: 15, color: colors.ink),
        decoration: InputDecoration(
          labelText: l10n.renameFieldLabel,
          errorText: _invalid ? l10n.nameRequired : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.save)),
      ],
    );
  }
}
