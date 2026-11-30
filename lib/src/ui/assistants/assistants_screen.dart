// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../about/about_screen.dart';
import '../detail/assistant_detail_screen.dart';
import '../detail/assistant_detail_view.dart';
import '../local/local_management_screen.dart';
import '../local/local_setup_screen.dart';
import '../widgets/brand.dart';
import '../widgets/empty_state.dart';
import '../widgets/top_bar.dart';
import 'add_assistant_sheet.dart';
import 'assistant_tile.dart';
import 'direct_add_sheet.dart';

/// The book of assistants: one column on phones, a rail beside the instrument
/// on wide windows. It also consumes the one auto-open request at launch.
final class AssistantsScreen extends StatefulWidget {
  /// Creates the screen.
  const AssistantsScreen({super.key});

  @override
  State<AssistantsScreen> createState() => _AssistantsScreenState();
}

final class _AssistantsScreenState extends State<AssistantsScreen> {
  static const double _wideBreakpoint = 920;

  bool _autoOpenHandled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumeAutoOpen());
    });
  }

  /// Opens the one assistant the user said should open at launch. A local
  /// environment that is not deployed yet lands on its management screen,
  /// which owns installation; everything else goes to its detail route, which
  /// connects and then opens the Harness.
  Future<void> _consumeAutoOpen() async {
    if (!mounted || _autoOpenHandled) return;
    _autoOpenHandled = true;
    final model = AppScope.read(context);
    final target = model.takeAutoOpenRequest();
    if (target == null || !mounted) return;
    if (target.kind == AssistantKind.local &&
        !(model.local?.installed ?? false)) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (context) => LocalManagementScreen(assistant: target),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => AssistantDetailScreen(
          assistant: target,
          autoConnect: true,
          openBrowserWhenOnline: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    return Scaffold(
      body: model.loadError != null
          ? _StorageError(model: model)
          : LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= _wideBreakpoint;
                return SafeArea(
                  child: wide
                      ? _buildWide(context, model)
                      : _buildNarrow(context, model),
                );
              },
            ),
    );
  }

  Widget _buildNarrow(BuildContext context, AppModel model) {
    final empty = model.book.isEmpty;
    return Column(
      children: [
        _RailBar(subtitle: null, onAbout: () => _openAbout(context)),
        Expanded(
          child: empty
              ? _EmptyBook(onAdd: () => _add(context, model, wide: false))
              : _list(context, model, wide: false),
        ),
        if (!empty) _addBar(context, model, wide: false),
      ],
    );
  }

  Widget _buildWide(BuildContext context, AppModel model) {
    final colors = DshColors.of(context);
    final assistants = model.book.byRecent();
    final selected =
        model.selectedAssistant ??
        (assistants.isEmpty ? null : assistants.first);
    return Row(
      children: [
        SizedBox(
          width: 388,
          child: Column(
            children: [
              _RailBar(
                subtitle: AppLocalizations.of(context).appTagline,
                onAbout: () => _openAbout(context),
              ),
              Expanded(
                child: assistants.isEmpty
                    ? _EmptyBook(onAdd: () => _add(context, model, wide: true))
                    : _list(context, model, wide: true),
              ),
              if (assistants.isNotEmpty) _addBar(context, model, wide: true),
            ],
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: colors.hairline),
        Expanded(
          child: selected == null
              ? const _BrandPane()
              : AssistantDetailView(assistant: selected, embedded: true),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, AppModel model, {required bool wide}) {
    final l10n = AppLocalizations.of(context);
    final assistants = model.book.byRecent();
    final selected = model.selectedAssistant ?? assistants.first;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.xs,
        0,
        DshSpace.xs,
        DshSpace.md,
      ),
      itemCount: assistants.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.sm,
              DshSpace.xs,
              DshSpace.sm,
              DshSpace.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.serversTitle,
                  style: Theme.of(context).textTheme.displayMedium,
                ),
                const SizedBox(height: DshSpace.xxs),
                Text(
                  l10n.serversSubtitle,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          );
        }
        final assistant = assistants[index - 1];
        final live = model.sessionAssistant?.id == assistant.id;
        return AssistantTile(
          assistant: assistant,
          session: live ? model.status : null,
          localPhase: assistant.kind == AssistantKind.local
              ? model.local?.phase
              : null,
          selected: wide && selected.id == assistant.id,
          showDivider: index < assistants.length,
          onTap: () {
            unawaited(model.selectAssistant(assistant));
            if (assistant.kind == AssistantKind.local) {
              // Boot the local Harness while the user reads the detail screen;
              // the taps that follow hit a warm server instead of a cold one.
              unawaited(model.prewarmLocal());
            }
            if (!wide) {
              unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        AssistantDetailScreen(assistant: assistant),
                  ),
                ),
              );
            }
          },
        );
      },
    );
  }

  Widget _addBar(BuildContext context, AppModel model, {required bool wide}) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.lg,
        DshSpace.xs,
        DshSpace.lg,
        DshSpace.md,
      ),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: () => _add(context, model, wide: wide),
          icon: const Icon(Icons.add_rounded, size: 20),
          label: Text(l10n.addServer),
        ),
      ),
    );
  }

  Future<void> _add(
    BuildContext context,
    AppModel model, {
    required bool wide,
  }) async {
    final outcome = await showModalBottomSheet<AddAssistantOutcome>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => AddAssistantSheet(model: model),
    );
    if (outcome == null || !context.mounted) return;
    switch (outcome) {
      case AddLocalRequested():
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (context) => LocalSetupScreen()),
        );
      case AddDirectRequested():
        final assistant = await showModalBottomSheet<DshAssistant>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          constraints: const BoxConstraints(maxWidth: 560),
          builder: (context) => DirectAddSheet(model: model),
        );
        if (assistant == null || !context.mounted) return;
        await _afterAdd(context, model, assistant, connect: true, wide: wide);
      case AddedPluginAssistant(:final assistant, :final connect):
        await _afterAdd(
          context,
          model,
          assistant,
          connect: connect,
          wide: wide,
        );
    }
  }

  /// Selects a freshly added assistant and, on phones, opens its detail route.
  Future<void> _afterAdd(
    BuildContext context,
    AppModel model,
    DshAssistant assistant, {
    required bool connect,
    required bool wide,
  }) async {
    await model.selectAssistant(assistant);
    if (connect) unawaited(model.connect(assistant));
    if (wide || !context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => AssistantDetailScreen(assistant: assistant),
      ),
    );
  }

  void _openAbout(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (context) => const AboutScreen()));
  }
}

final class _RailBar extends StatelessWidget {
  const _RailBar({required this.subtitle, required this.onAbout});

  final String? subtitle;
  final VoidCallback onAbout;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return TopBar(
      leading: Center(child: WhaleMark(size: 24, color: colors.ink)),
      title: l10n.appName,
      subtitle: subtitle,
      actions: [
        IconButton(
          onPressed: onAbout,
          tooltip: l10n.settingsTitle,
          icon: const Icon(Icons.settings_outlined, size: 21),
        ),
      ],
    );
  }
}

final class _BrandPane extends StatelessWidget {
  const _BrandPane();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(DshSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WhaleMark(size: 72, color: colors.ink),
            const SizedBox(height: DshSpace.xl),
            Text(l10n.appName, style: textTheme.displayMedium),
            const SizedBox(height: DshSpace.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                l10n.appTagline,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: DshSpace.xl),
            WaitingTrace(width: 168),
          ],
        ),
      ),
    );
  }
}

final class _EmptyBook extends StatelessWidget {
  const _EmptyBook({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return EmptyState(
      title: l10n.emptyTitle,
      body: l10n.emptyBody,
      action: FilledButton.icon(
        onPressed: onAdd,
        icon: const Icon(Icons.add_rounded, size: 20),
        label: Text(l10n.addServer),
      ),
    );
  }
}

final class _StorageError extends StatelessWidget {
  const _StorageError({required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final error = model.loadError;
    return SafeArea(
      child: Column(
        children: [
          TopBar(
            leading: const Center(child: WhaleMark()),
            title: l10n.appName,
          ),
          Expanded(
            child: EmptyState(
              title: l10n.storageErrorTitle,
              body: l10n.storageErrorBody,
              action: Column(
                children: [
                  FilledButton(
                    onPressed: model.resetBook,
                    child: Text(l10n.resetStorage),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DshSpace.sm),
                    Text(
                      error.message,
                      textAlign: TextAlign.center,
                      style: DshType.mono(size: 11, color: colors.inkMuted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
