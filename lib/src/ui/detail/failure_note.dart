// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';
import '../format.dart';

/// The one failure box: the sentence for the reason, an optional hint that
/// says what to try (the direct server help, the local setup note), and the
/// technical detail behind a quiet disclosure.
final class FailureNote extends StatefulWidget {
  /// Creates the note.
  const FailureNote({super.key, required this.status, this.hint});

  /// The failed session snapshot.
  final SessionStatus status;

  /// A second, quieter line under the sentence.
  final String? hint;

  @override
  State<FailureNote> createState() => _FailureNoteState();
}

final class _FailureNoteState extends State<FailureNote> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final l10n = AppLocalizations.of(context);
    final detail = widget.status.detail;
    final hint = widget.hint;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(DshRadius.control),
        border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DshSpace.md,
          DshSpace.sm + 2,
          DshSpace.sm,
          DshSpace.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 16,
                  color: colors.danger,
                ),
                const SizedBox(width: DshSpace.xs),
                Expanded(
                  child: Text(
                    failureSentence(l10n, widget.status.failure),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.ink),
                  ),
                ),
              ],
            ),
            if (hint != null && hint.isNotEmpty) ...[
              const SizedBox(height: DshSpace.xs),
              Text(
                hint,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.inkSecondary),
              ),
            ],
            if (detail != null && detail.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _open = !_open),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: EdgeInsets.zero,
                    foregroundColor: colors.inkSecondary,
                  ),
                  child: Text(
                    l10n.failureDetailLabel,
                    style: DshType.sans(size: 12, color: colors.inkSecondary),
                  ),
                ),
              ),
              if (_open)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    detail,
                    style: DshType.mono(size: 11.5, color: colors.inkMuted),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
