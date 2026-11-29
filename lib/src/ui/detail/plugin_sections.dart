// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import '../widgets/controls.dart';
import '../widgets/surface.dart';

/// Everything a plugin assistant keeps: the key this device presents, the
/// server facts and the two ports of the tunnel. Only shown for plugin links;
/// the direct and local modes carry no tailcat key.
final class PluginSections extends StatelessWidget {
  /// Creates the sections.
  const PluginSections({
    super.key,
    required this.assistant,
    required this.info,
    required this.status,
    required this.live,
  });

  /// The plugin assistant; [assistant.plugin] must be set.
  final DshAssistant assistant;

  /// The address metadata, when this build could read it.
  final AddressInfo? info;

  /// The session snapshot; idle when this assistant is not the live one.
  final SessionStatus status;

  /// Whether this assistant owns the live session.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final link = assistant.plugin!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          l10n.sectionKey,
          trailing: CopyIconButton(
            text: link.publicKey,
            copiedMessage: l10n.copied,
            tooltip: l10n.copyKey,
          ),
        ),
        Panel(
          borderRadius: DshRadius.control,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                link.publicKey,
                style: DshType.mono(
                  size: 12.5,
                  color: colors.ink,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: DshSpace.sm),
              Text(
                l10n.keyHelp,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.inkMuted),
              ),
            ],
          ),
        ),
        SectionLabel(l10n.sectionServer),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: DetailRows(
            rows: [
              DetailRow(
                label: l10n.fieldAddress,
                value: shortAddress(link.address),
                mono: true,
                trailing: CopyIconButton(
                  text: link.address,
                  copiedMessage: l10n.addressCopied,
                  tooltip: l10n.copyAddress,
                ),
              ),
              DetailRow(
                label: l10n.fieldServerKey,
                value: info == null
                    ? l10n.notAvailable
                    : shortKey(info!.publicKey),
                mono: true,
                valueColor: info == null ? colors.inkMuted : null,
                trailing: info == null
                    ? null
                    : CopyIconButton(
                        text: info!.publicKey,
                        copiedMessage: l10n.copied,
                        tooltip: l10n.copy,
                      ),
              ),
              DetailRow(
                label: l10n.fieldRelay,
                value: _relayText(l10n, info),
                mono: info != null && !info!.selfContained,
                valueColor: info == null ? colors.inkMuted : null,
              ),
              DetailRow(
                label: l10n.fieldPreshared,
                value: info == null
                    ? l10n.notAvailable
                    : info!.hasPresharedKey
                    ? l10n.valuePresent
                    : l10n.valueAbsent,
                valueColor: info == null ? colors.inkMuted : null,
              ),
            ],
          ),
        ),
        SectionLabel(l10n.sectionPorts),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: DetailRows(
            rows: [
              DetailRow(
                label: l10n.fieldTunnelPort,
                value: '${link.tunnelPort}',
                mono: true,
              ),
              DetailRow(
                label: l10n.fieldLocalPort,
                value: _localPortText(l10n, link, status, live),
                mono: live && status.localPort != null,
              ),
            ],
          ),
        ),
        const SizedBox(height: DshSpace.xs),
        Text(
          l10n.notePorts,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.inkMuted),
        ),
        if (live && status.phase != SessionPhase.idle) ...[
          SectionLabel(l10n.sectionTraffic),
          Panel(
            padding: const EdgeInsets.symmetric(
              horizontal: DshSpace.md,
              vertical: DshSpace.xxs,
            ),
            borderRadius: DshRadius.control,
            child: DetailRows(
              rows: [
                DetailRow(
                  label: l10n.fieldSent,
                  value: formatBytes(status.bytesUp),
                  mono: true,
                ),
                DetailRow(
                  label: l10n.fieldReceived,
                  value: formatBytes(status.bytesDown),
                  mono: true,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _relayText(AppLocalizations l10n, AddressInfo? info) {
    if (info == null) return l10n.notAvailable;
    if (info.selfContained) return l10n.relayEmbedded;
    return l10n.relayRegion('${info.regionId}');
  }

  static String _localPortText(
    AppLocalizations l10n,
    PluginLink link,
    SessionStatus status,
    bool live,
  ) {
    final bound = status.localPort;
    if (live && bound != null) return '$bound';
    if (link.forwardedPort == 0) return l10n.valueAutomatic;
    return '${link.forwardedPort}';
  }
}
