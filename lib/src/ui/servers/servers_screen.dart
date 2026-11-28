// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../about/about_screen.dart';
import '../detail/server_detail_screen.dart';
import '../detail/server_detail_view.dart';
import '../widgets/brand.dart';
import '../widgets/empty_state.dart';
import '../widgets/top_bar.dart';
import 'add_server_sheet.dart';
import 'server_tile.dart';

/// The book of servers: one column on phones, a rail beside the instrument on
/// wide windows.
final class ServersScreen extends StatelessWidget {
  /// Creates the screen.
  const ServersScreen({super.key});

  static const double _wideBreakpoint = 920;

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
    final empty = model.book.servers.isEmpty;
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
    final servers = model.book.byRecent();
    final selected =
        model.selectedServer ?? (servers.isEmpty ? null : servers.first);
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
                child: servers.isEmpty
                    ? _EmptyBook(onAdd: () => _add(context, model, wide: true))
                    : _list(context, model, wide: true),
              ),
              if (servers.isNotEmpty) _addBar(context, model, wide: true),
            ],
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: colors.hairline),
        Expanded(
          child: selected == null
              ? const _BrandPane()
              : ServerDetailView(server: selected, embedded: true),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, AppModel model, {required bool wide}) {
    final l10n = AppLocalizations.of(context);
    final servers = model.book.byRecent();
    final selected = model.selectedServer ?? servers.first;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.xs,
        0,
        DshSpace.xs,
        DshSpace.md,
      ),
      itemCount: servers.length + 1,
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
        final server = servers[index - 1];
        final live = model.sessionServer?.id == server.id;
        return ServerTile(
          server: server,
          session: live ? model.status : null,
          selected: wide && selected.id == server.id,
          showDivider: index < servers.length,
          onTap: () {
            if (wide) {
              unawaited(model.selectServer(server));
            } else {
              unawaited(model.selectServer(server));
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => ServerDetailScreen(server: server),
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
    final result = await showModalBottomSheet<AddedServer>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => AddServerSheet(model: model),
    );
    if (result == null || !context.mounted) return;
    await model.selectServer(result.server);
    if (result.connect) unawaited(model.connect(result.server));
    if (!wide && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => ServerDetailScreen(server: result.server),
        ),
      );
    }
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
          tooltip: l10n.aboutTitle,
          icon: const Icon(Icons.info_outline_rounded, size: 21),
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
            leading: const Center(child: WhaleMark(size: 22)),
            title: l10n.appName,
          ),
          Expanded(
            child: EmptyState(
              title: l10n.storageErrorTitle,
              body: l10n.storageErrorBody,
              action: Column(
                children: [
                  FilledButton(
                    onPressed: () => model.resetBook(),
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
