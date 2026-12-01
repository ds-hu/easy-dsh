// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../theme/tokens.dart';
import '../widgets/brand.dart';
import '../widgets/surface.dart';
import 'local_format.dart';

/// The back affordance every local screen's bar carries.
final class LocalBackButton extends StatelessWidget {
  /// Creates the button.
  const LocalBackButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: () => Navigator.of(context).maybePop(),
    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    icon: const Icon(Icons.arrow_back_rounded, size: 22),
  );
}

/// The provisioning steps, one quiet row each, with the overall progress line
/// underneath. Used while deploying and while updating.
final class LocalStepList extends StatelessWidget {
  /// Creates the list.
  const LocalStepList({super.key, required this.steps, required this.progress});

  /// The steps in plan order.
  final List<LocalDeployEvent> steps;

  /// The overall fraction, 0 to 1.
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < steps.length; index++) ...[
          if (index > 0) const Hairline(),
          _StepRow(progress: steps[index]),
        ],
        const SizedBox(height: DshSpace.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(DshRadius.pill),
          child: LinearProgressIndicator(
            value: progress.clamp(0.0, 1.0).toDouble(),
            minHeight: 2,
            backgroundColor: colors.hairline,
            color: colors.accent,
          ),
        ),
      ],
    );
  }
}

final class _StepRow extends StatelessWidget {
  const _StepRow({required this.progress});

  final LocalDeployEvent progress;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final l10n = AppLocalizations.of(context);
    final (glyph, color) = stepGlyph(colors, progress.state);
    final word = stepStateWord(l10n, progress.state);
    final detail = progress.detail;
    final fraction = progress.fraction;
    final running = progress.state == LocalStepState.running;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DshSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: Center(
              child: running
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: colors.inkSecondary,
                      ),
                    )
                  : Icon(glyph, size: 16, color: color),
            ),
          ),
          const SizedBox(width: DshSpace.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        stepLabel(l10n, progress.step),
                        style: DshType.sans(
                          size: 14,
                          weight: running ? FontWeight.w500 : FontWeight.w400,
                          color: progress.state == LocalStepState.pending
                              ? colors.inkMuted
                              : colors.ink,
                        ),
                      ),
                    ),
                    if (word != null)
                      Text(
                        word,
                        style: DshType.sans(
                          size: 12,
                          color: progress.state == LocalStepState.failed
                              ? colors.danger
                              : colors.inkMuted,
                        ),
                      ),
                  ],
                ),
                if (running && fraction != null) ...[
                  const SizedBox(height: DshSpace.xxs + 2),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(DshRadius.pill),
                    child: LinearProgressIndicator(
                      value: fraction.clamp(0.0, 1.0).toDouble(),
                      minHeight: 1.5,
                      backgroundColor: colors.hairline,
                      color: colors.inkSecondary,
                    ),
                  ),
                ],
                if (detail != null && detail.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.mono(size: 11, color: colors.inkMuted),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A wrap of actions: the primary first, secondaries after it. Wraps instead
/// of squashing on a phone.
final class LocalActionRow extends StatelessWidget {
  /// Creates the row.
  const LocalActionRow({super.key, required this.children});

  /// The buttons, in reading order.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: DshSpace.xs,
    runSpacing: DshSpace.xs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
}

/// The live breath while the server runs; a still, muted dot otherwise.
final class LocalStatusDot extends StatelessWidget {
  /// Creates the dot.
  const LocalStatusDot({super.key, required this.live, this.size = 7});

  /// Whether the server is up.
  final bool live;

  /// The dot's diameter.
  final double size;

  @override
  Widget build(BuildContext context) {
    if (live) {
      return LiveDot(color: DshColors.of(context).accent, size: size);
    }
    final colors = DshColors.of(context);
    return SizedBox(
      width: size * 2.4,
      height: size * 2.4,
      child: Center(
        child: SizedBox(
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.inkMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

/// A setting row: the label and its quiet explanation on the left, the switch
/// on the right.
final class SettingSwitchRow extends StatelessWidget {
  /// Creates the row.
  const SettingSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.caption,
  });

  /// The setting's name.
  final String title;

  /// A sentence under the name.
  final String? caption;

  /// The current state.
  final bool value;

  /// Called when the switch moves; null disables it.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    // One announcement for the whole row: a bare switch reads as "on" with no
    // hint of which setting it belongs to.
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: textTheme.bodyMedium),
                if (caption != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    caption!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: DshSpace.sm),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// A quiet note: a sentence, a mono detail line, and an optional action.
///
/// Failures use [danger]; informational notes (not installed, update check
/// failed) stay on the raised surface with an info glyph.
final class LocalNotice extends StatelessWidget {
  /// Creates the note.
  const LocalNotice({
    super.key,
    required this.message,
    this.detail,
    this.action,
    this.danger = true,
  });

  /// The sentence.
  final String message;

  /// Technical detail, shown small and monospaced.
  final String? detail;

  /// An action at the bottom-left of the note.
  final Widget? action;

  /// Whether the note describes something broken.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final tone = danger ? colors.danger : colors.inkSecondary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: danger ? colors.danger.withValues(alpha: 0.07) : colors.raised,
        borderRadius: BorderRadius.circular(DshRadius.control),
        border: Border.all(
          color: danger
              ? colors.danger.withValues(alpha: 0.25)
              : colors.hairline,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DshSpace.md,
          DshSpace.sm,
          DshSpace.md,
          DshSpace.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  danger
                      ? Icons.error_outline_rounded
                      : Icons.info_outline_rounded,
                  size: 16,
                  color: tone,
                ),
                const SizedBox(width: DshSpace.xs),
                Expanded(
                  child: Text(
                    message,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.ink),
                  ),
                ),
              ],
            ),
            if (detail != null && detail!.trim().isNotEmpty) ...[
              const SizedBox(height: DshSpace.xxs + 2),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Text(
                  detail!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: DshType.mono(size: 11, color: colors.inkMuted),
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: DshSpace.xs),
              Padding(padding: const EdgeInsets.only(left: 24), child: action!),
            ],
          ],
        ),
      ),
    );
  }
}
