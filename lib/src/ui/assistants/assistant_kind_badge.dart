// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';

/// The mode of an assistant in one quiet chip: plugin, direct or local. It
/// names the way the Harness is reached, not the state of it; the teal is
/// saved for the wire.
final class AssistantKindBadge extends StatelessWidget {
  /// Creates the badge.
  const AssistantKindBadge({super.key, required this.kind});

  /// The kind to name.
  final AssistantKind kind;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final label = switch (kind) {
      AssistantKind.plugin => l10n.kindPlugin,
      AssistantKind.direct => l10n.kindDirect,
      AssistantKind.local => l10n.kindLocal,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DshSpace.xs - 2,
        vertical: 1,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(DshRadius.chip),
        border: Border.all(color: colors.hairline),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DshType.sans(
          size: 9.5,
          weight: FontWeight.w600,
          color: colors.inkMuted,
          height: 1.3,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
