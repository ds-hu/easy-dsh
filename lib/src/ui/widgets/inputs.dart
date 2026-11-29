// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// A small tracked label above a text field.
final class LabeledField extends StatelessWidget {
  /// Creates the field wrapper.
  const LabeledField({
    super.key,
    required this.label,
    required this.child,
    this.hint,
  });

  /// The label.
  final String label;

  /// The field itself.
  final Widget child;

  /// A helper line under the field.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: DshType.sans(
            size: 11,
            weight: FontWeight.w600,
            color: colors.inkMuted,
            letterSpacing: 0.9,
          ),
        ),
        const SizedBox(height: DshSpace.xs),
        child,
        if (hint != null) ...[
          const SizedBox(height: DshSpace.xs),
          Text(
            hint!,
            style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
          ),
        ],
      ],
    );
  }
}
