// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import 'brand.dart';

/// The waiting illustration plus a sentence: used when there is nothing to
/// show yet.
final class EmptyState extends StatelessWidget {
  /// Creates the empty state.
  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    this.action,
    this.maxWidth = 340,
  });

  /// The headline.
  final String title;

  /// The explanation.
  final String body;

  /// The primary action, if any.
  final Widget? action;

  /// How wide the explanation may get.
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(DshSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                WaitingTrace(width: 152),
                const SizedBox(width: DshSpace.sm),
                WhaleMark(size: 26, color: colors.inkMuted),
              ],
            ),
            const SizedBox(height: DshSpace.xl),
            Text(title, style: textTheme.headlineSmall),
            const SizedBox(height: DshSpace.xs),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Text(
                body,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: DshSpace.xl),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
