// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import '../trace/signal_trace.dart';
import '../widgets/surface.dart';

/// One saved server in the list: its name, its address tail, and — when it is
/// the live one — the wire and the last reading.
final class ServerTile extends StatelessWidget {
  /// Creates the tile.
  const ServerTile({
    super.key,
    required this.server,
    required this.session,
    required this.onTap,
    this.selected = false,
    this.showDivider = true,
  });

  /// The saved server.
  final SavedServer server;

  /// The session status, when this server is the live one.
  final SessionStatus? session;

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
    final reading = _reading(l10n, status);
    final readingColor = switch (status?.phase) {
      SessionPhase.failed => colors.danger,
      SessionPhase.online =>
        status!.path != null && !status.path!.direct
            ? colors.relay
            : colors.inkSecondary,
      _ => colors.inkMuted,
    };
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
                      Text(
                        server.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              shortAddress(server.address),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DshType.mono(
                                size: 12,
                                color: colors.inkMuted,
                              ),
                            ),
                          ),
                          Text(
                            ' · ${server.tunnelPort}',
                            style: DshType.mono(
                              size: 12,
                              color: colors.inkMuted,
                            ),
                          ),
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

  static String _reading(AppLocalizations l10n, SessionStatus? status) {
    if (status == null) return '';
    return switch (status.phase) {
      SessionPhase.idle => '',
      SessionPhase.connecting => l10n.statusConnecting,
      SessionPhase.stopping => l10n.statusStopping,
      SessionPhase.failed => l10n.statusFailed,
      SessionPhase.online =>
        status.path == null
            ? l10n.probing
            : formatLatency(status.path!.latency),
    };
  }
}
