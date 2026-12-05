// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import 'brand.dart';

/// The state of a session as a tinted pill: a dot and a word, nothing more.
final class StatusPill extends StatelessWidget {
  /// Creates the pill.
  const StatusPill({
    super.key,
    required this.phase,
    this.path,
    this.local = false,
  });

  /// The session's phase.
  final SessionPhase phase;

  /// The latest path, to tell a direct connection from a detour.
  final TunnelPath? path;

  /// Whether the Harness runs on this device, where no path is measured.
  final bool local;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final l10n = AppLocalizations.of(context);
    final color = switch (phase) {
      SessionPhase.online =>
        path != null && !path!.direct ? colors.relay : colors.accent,
      SessionPhase.connecting || SessionPhase.stopping => colors.inkSecondary,
      SessionPhase.failed => colors.danger,
      SessionPhase.idle => colors.inkMuted,
    };
    // The page title already names the phase, so the pill answers the next
    // question: is this path direct, or going through a relay?
    final label = switch (phase) {
      SessionPhase.online when local => l10n.pathLocal,
      SessionPhase.online when path != null && !path!.direct =>
        l10n.pathRelayed(path!.relayLabel),
      SessionPhase.online when path != null => l10n.pathDirect,
      _ => statusWord(l10n, phase),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DshSpace.sm,
        vertical: DshSpace.xxs + 1,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(DshRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LiveDot(color: color, size: 6, pulse: phase == SessionPhase.online),
          const SizedBox(width: DshSpace.xxs + 2),
          Text(
            label,
            style: DshType.sans(
              size: 12,
              weight: FontWeight.w500,
              color: color,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Copies [text] and says so. Every copy in the app goes through this.
final class CopyIconButton extends StatelessWidget {
  /// Creates the button.
  const CopyIconButton({
    super.key,
    required this.text,
    required this.copiedMessage,
    this.tooltip,
    this.iconSize = 18,
  });

  /// What goes to the clipboard.
  final String text;

  /// The confirmation shown after copying.
  final String copiedMessage;

  /// The tooltip; defaults to the copy label.
  final String? tooltip;

  /// The glyph's size.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) showToast(context, copiedMessage);
      },
      tooltip: tooltip ?? l10n.copy,
      iconSize: iconSize,
      icon: const Icon(Icons.copy_rounded),
    );
  }
}

/// The app's toast: one line, floating above the page, gone quickly.
///
/// [duration] is for the few messages that ask the user to remember something,
/// such as where a downloaded file was saved.
void showToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 1800),
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: duration));
}

/// The three-dot menu used in the detail and browser bars.
final class MoreMenu extends StatelessWidget {
  /// Creates the menu.
  const MoreMenu({super.key, required this.items, required this.onSelected});

  /// The entries.
  final List<PopupMenuEntry<String>> items;

  /// Called with the value of the chosen entry.
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: onSelected,
      tooltip: AppLocalizations.of(context).more,
      icon: const Icon(Icons.more_horiz_rounded),
      position: PopupMenuPosition.under,
      color: DshColors.of(context).surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DshRadius.control),
        side: BorderSide(color: DshColors.of(context).hairline),
      ),
      itemBuilder: (context) => items,
    );
  }
}

/// A menu entry with a leading glyph.
PopupMenuItem<String> menuItem(
  BuildContext context, {
  required String value,
  required IconData icon,
  required String label,
  bool destructive = false,
}) {
  final colors = DshColors.of(context);
  final color = destructive ? colors.danger : colors.ink;
  return PopupMenuItem<String>(
    value: value,
    height: 44,
    child: Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: DshSpace.sm),
        Text(
          label,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
        ),
      ],
    ),
  );
}
