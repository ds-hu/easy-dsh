// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/controls.dart';
import '../widgets/empty_state.dart';
import '../widgets/top_bar.dart';
import 'local_widgets.dart';

/// The recent `dsh web` output, oldest at the top. The list is reversed so the
/// newest line stays at the bottom while the server is running, and scrolling
/// up stops following it.
final class LocalLogsScreen extends StatelessWidget {
  /// Creates the screen.
  const LocalLogsScreen({super.key, required this.assistant});

  /// The local assistant whose server log is shown.
  final DshAssistant assistant;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = model.local;
    final logs = controller?.logs ?? const <String>[];
    return Scaffold(
      body: Column(
        children: [
          TopBar(
            leading: const LocalBackButton(),
            title: l10n.logsTitle,
            showBorder: true,
            actions: [
              if (controller != null && logs.isNotEmpty)
                MoreMenu(
                  items: [
                    menuItem(
                      context,
                      value: 'copy',
                      icon: Icons.copy_rounded,
                      label: l10n.logsCopy,
                    ),
                    menuItem(
                      context,
                      value: 'clear',
                      icon: Icons.delete_sweep_outlined,
                      label: l10n.logsClear,
                      destructive: true,
                    ),
                  ],
                  onSelected: (value) {
                    switch (value) {
                      case 'copy':
                        unawaited(_copy(context, l10n, logs));
                      case 'clear':
                        controller.clearLogs();
                    }
                  },
                ),
            ],
          ),
          Expanded(
            child: controller == null
                ? EmptyState(
                    title: l10n.localUnsupportedTitle,
                    body: l10n.localUnsupported,
                  )
                : logs.isEmpty
                ? EmptyState(title: l10n.logsTitle, body: l10n.logsEmpty)
                : _LogList(lines: logs),
          ),
        ],
      ),
    );
  }

  Future<void> _copy(
    BuildContext context,
    AppLocalizations l10n,
    List<String> logs,
  ) async {
    await Clipboard.setData(ClipboardData(text: logs.join('\n')));
    if (context.mounted) showToast(context, l10n.copied);
  }
}

final class _LogList extends StatelessWidget {
  const _LogList({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SelectionArea(
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(
          DshSpace.lg,
          DshSpace.xs,
          DshSpace.lg,
          DshSpace.lg,
        ),
        itemCount: lines.length,
        itemBuilder: (context, index) {
          final line = lines[lines.length - 1 - index];
          final split = _splitStamp(line);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (split != null) ...[
                  Text(
                    split.$1,
                    style: DshType.mono(
                      size: 11,
                      color: colors.inkMuted,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(width: DshSpace.xs),
                ],
                Expanded(
                  child: Text(
                    split?.$2 ?? line,
                    style: DshType.mono(
                      size: 11,
                      color: colors.inkSecondary,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Splits the controller's `HH:MM:SS  line` prefix from the command output,
  /// so the stamps read as a quiet column.
  static (String, String)? _splitStamp(String line) {
    if (line.length < 10) return null;
    if (line[2] != ':' || line[5] != ':' || line[8] != ' ') return null;
    final rest = line.substring(9).trimLeft();
    if (rest.isEmpty) return null;
    return (line.substring(0, 8), rest);
  }
}
