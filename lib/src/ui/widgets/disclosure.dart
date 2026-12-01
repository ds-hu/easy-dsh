// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import 'surface.dart';

/// A section heading that hides technical content until it is asked for.
///
/// The app keeps the everyday path short and puts what only an advanced user
/// needs behind one of two disclosures: "Advanced settings" for things that
/// can be changed (ports, versions, environment variables, maintenance) and
/// "Details" for things that are only read (versions, paths, logs, keys). The
/// collapsed state is a real answer, not decoration:
/// the heading and its [caption] still say what is inside.
final class Disclosure extends StatefulWidget {
  /// Creates a disclosure; [initiallyOpen] is for tests and for screens that
  /// open on a failure.
  const Disclosure({
    super.key,
    required this.title,
    required this.child,
    this.caption,
    this.initiallyOpen = false,
  });

  /// The heading, e.g. `高级设置`.
  final String title;

  /// The content revealed on tap.
  final Widget child;

  /// A quiet one-line summary shown whether open or closed.
  final String? caption;

  /// Whether the content starts visible.
  final bool initiallyOpen;

  @override
  State<Disclosure> createState() => _DisclosureState();
}

final class _DisclosureState extends State<Disclosure> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(DshRadius.chip),
            child: Padding(
              padding: const EdgeInsets.only(
                top: DshSpace.xl,
                bottom: DshSpace.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: sectionLabelStyle(colors)),
                        if (widget.caption != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            widget.caption!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.inkMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: DshSpace.xs),
                  Icon(
                    _open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open) ...[const SizedBox(height: DshSpace.xxs), widget.child],
      ],
    );
  }
}
