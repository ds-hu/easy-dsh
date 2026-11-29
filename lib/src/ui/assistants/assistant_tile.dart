// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import '../trace/signal_trace.dart';
import '../widgets/surface.dart';
import 'assistant_kind_badge.dart';
import 'local_status.dart';

/// One saved assistant in the list: its name, its mode, where it points, and —
/// when it is the live one — the wire and the last reading.
final class AssistantTile extends StatelessWidget {
  /// Creates the tile.
  const AssistantTile({
    super.key,
    required this.assistant,
    required this.session,
    required this.localPhase,
    required this.onTap,
    this.selected = false,
    this.showDivider = true,
  });

  /// The saved assistant.
  final DshAssistant assistant;

  /// The session status, when this assistant is the live one.
  final SessionStatus? session;

  /// The local environment's phase, for a local assistant.
  final LocalPhase? localPhase;

  /// Called when the tile is tapped.
  final VoidCallback onTap;

  /// Whether the tile is the selected one in the two-pane layout.
  final bool selected;

  /// Whether to draw a hairline under the tile.
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final status = session;
    final traceState = status == null
        ? TraceState.idle
        : traceStateOf(status.phase, status.path);
    final reading = _reading(
      l10n,
      status,
      local: assistant.kind == AssistantKind.local,
    );
    final readingColor = switch (status?.phase) {
      SessionPhase.failed => colors.danger,
      SessionPhase.online =>
        status!.path != null && !status.path!.direct
            ? colors.relay
            : colors.inkSecondary,
      _ => colors.inkMuted,
    };
    final secondary = _secondary(context, l10n, colors);
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(DshRadius.control),
          child: AnimatedContainer(
            duration: DshMotion.quick,
            curve: DshMotion.ease,
            padding: const EdgeInsets.symmetric(
              horizontal: DshSpace.sm,
              vertical: DshSpace.sm + 2,
            ),
            decoration: BoxDecoration(
              color: selected ? colors.raised : Colors.transparent,
              borderRadius: BorderRadius.circular(DshRadius.control),
              border: Border.all(
                color: selected ? colors.hairline : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              assistant.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium,
                            ),
                          ),
                          if (assistant.autoOpen) ...[
                            const SizedBox(width: DshSpace.xxs + 2),
                            Tooltip(
                              message: l10n.autoOpen,
                              child: Icon(
                                Icons.play_circle_outline,
                                size: 13,
                                color: colors.inkMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          AssistantKindBadge(kind: assistant.kind),
                          const SizedBox(width: DshSpace.xs - 2),
                          Expanded(child: secondary),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: DshSpace.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    MiniTrace(state: traceState),
                    const SizedBox(height: 4),
                    Text(
                      reading,
                      style: status?.isOnline ?? false
                          ? DshType.mono(size: 11.5, color: readingColor)
                          : DshType.sans(
                              size: 11,
                              color: readingColor,
                              height: 1.2,
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: DshSpace.sm),
            child: Hairline(),
          ),
      ],
    );
  }

  /// The quiet second line: the address a remote assistant points at, or the
  /// local environment's state. Never a secret and never a raw path.
  Widget _secondary(
    BuildContext context,
    AppLocalizations l10n,
    DshColors colors,
  ) {
    if (assistant.kind == AssistantKind.local) {
      return Text(
        localStatusWord(l10n, localPhase),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: DshType.sans(
          size: 12,
          color: localStatusColor(colors, localPhase),
        ),
      );
    }
    final address = assistant.addressLabel;
    return Text(
      address.isEmpty ? l10n.notAvailable : shortAddress(address),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: DshType.mono(size: 12, color: colors.inkMuted),
    );
  }

  static String _reading(
    AppLocalizations l10n,
    SessionStatus? status, {
    required bool local,
  }) {
    if (status == null) return '';
    return switch (status.phase) {
      SessionPhase.idle => '',
      SessionPhase.connecting => l10n.statusConnecting,
      SessionPhase.stopping => l10n.statusStopping,
      SessionPhase.failed => l10n.statusFailed,
      // A local Harness is a loopback away: there is no round trip worth
      // printing, so the tile says nothing rather than a meaningless figure.
      SessionPhase.online when local => '',
      SessionPhase.online =>
        status.path == null
            ? l10n.probing
            : formatLatency(status.path!.latency),
    };
  }
}
