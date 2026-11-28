// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// A one-pixel rule.
final class Hairline extends StatelessWidget {
  /// Creates a rule; when [vertical], it runs top to bottom.
  const Hairline({super.key, this.vertical = false, this.color});

  /// Whether the rule is vertical.
  final bool vertical;

  /// Overrides the theme's hairline colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final paint = color ?? DshColors.of(context).hairline;
    return vertical
        ? SizedBox(
            width: 1,
            height: double.infinity,
            child: ColoredBox(color: paint),
          )
        : SizedBox(
            height: 1,
            width: double.infinity,
            child: ColoredBox(color: paint),
          );
  }
}

/// A surface panel: the only container in the app. No shadows; a hairline
/// edge and a nested radius instead.
final class Panel extends StatelessWidget {
  /// Creates a panel.
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(DshSpace.lg),
    this.color,
    this.borderRadius = DshRadius.panel,
  });

  /// The content.
  final Widget child;

  /// Space between the edge and the content.
  final EdgeInsetsGeometry padding;

  /// Overrides the surface colour (e.g. for the raised variant).
  final Color? color;

  /// The corner radius; pages use [DshRadius.panel], inset figures may use
  /// [DshRadius.control].
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? colors.surface,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: colors.hairline),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// The small tracked label above a group of things: `PUBLIC KEY`,
/// `CONNECTION`, `PORTS`.
final class SectionLabel extends StatelessWidget {
  /// Creates the label.
  const SectionLabel(this.text, {super.key, this.trailing});

  /// The label text.
  final String text;

  /// An optional widget on the same line, right-aligned.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: DshSpace.xl, bottom: DshSpace.xs),
      child: Row(
        children: [
          Expanded(child: Text(text, style: sectionLabelStyle(colors))),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A label/value row inside a [Panel], separated by a hairline by its parent.
final class DetailRow extends StatelessWidget {
  /// Creates the row.
  const DetailRow({
    super.key,
    required this.label,
    required this.value,
    this.mono = false,
    this.trailing,
    this.onTap,
    this.maxLines = 1,
    this.valueColor,
  });

  /// The small label on the left.
  final String label;

  /// The value, usually a figure, port, key or address.
  final String value;

  /// Whether the value uses the monospaced face.
  final bool mono;

  /// An action at the end of the row.
  final Widget? trailing;

  /// Called when the row is tapped.
  final VoidCallback? onTap;

  /// How many lines the value may wrap to.
  final int maxLines;

  /// Overrides the value colour (e.g. for a relayed path).
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final style = mono
        ? DshType.mono(
            size: 13,
            weight: FontWeight.w400,
            color: valueColor ?? colors.ink,
          )
        : textTheme.bodyMedium!.copyWith(color: valueColor ?? colors.ink);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DshSpace.sm + 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 92,
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
              ),
            ),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Text(
                value,
                style: style,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: DshSpace.xs),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Rows inside one [Panel] with hairlines between them, but not at the ends.
final class DetailRows extends StatelessWidget {
  /// Creates the list.
  const DetailRows({super.key, required this.rows});

  /// The rows.
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var index = 0; index < rows.length; index++) {
      if (index > 0) children.add(const Hairline());
      children.add(rows[index]);
    }
    return Column(children: children);
  }
}
