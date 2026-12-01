// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// A header bar that belongs to the page rather than the platform: a back
/// affordance, a title, and at most two quiet actions.
final class TopBar extends StatelessWidget {
  /// Creates a bar.
  const TopBar({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.showBorder = false,
  });

  /// The widget before the title, usually a back button or a mark.
  final Widget? leading;

  /// The title.
  final String title;

  /// A second, quieter line under the title.
  final String? subtitle;

  /// Actions on the right.
  final List<Widget> actions;

  /// Whether a hairline closes the bar.
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      bottom: false,
      child: Container(
        // A minimum rather than a fixed height: the bar must grow with the
        // user's text size instead of clipping the title.
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.xs,
          vertical: DshSpace.xxs,
        ),
        decoration: showBorder
            ? BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.hairline)),
              )
            : null,
        child: Row(
          children: [
            if (leading != null)
              SizedBox(width: 48, child: Center(child: leading))
            else
              const SizedBox(width: DshSpace.md),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      color: colors.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.inkMuted,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}
