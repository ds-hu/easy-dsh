// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/surface.dart';

/// The one switch every assistant has: open it when the app starts. It is
/// exclusive by construction — the book clears the others — so this page only
/// shows the current truth and asks the model to change it.
final class StartupSection extends StatelessWidget {
  /// Creates the section.
  const StartupSection({super.key, required this.assistant});

  /// The assistant whose switch is shown.
  final DshAssistant assistant;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final model = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.sectionStartup),
        Panel(
          borderRadius: DshRadius.control,
          child: MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.autoOpen,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: DshSpace.xxs),
                      Text(
                        l10n.autoOpenHelp,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.inkMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: DshSpace.sm),
                Switch(
                  value: assistant.autoOpen,
                  onChanged: (value) =>
                      model.setAutoOpen(assistant, open: value),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
