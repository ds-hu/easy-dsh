// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../browser/browser_screen.dart';
import '../format.dart';
import '../trace/latency_strip.dart';
import '../trace/signal_trace.dart';
import '../widgets/controls.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';

/// The instrument for one server: the wire, its live figure, the history, the
/// device key, and the facts behind a disclosure.
final class ServerDetailView extends StatelessWidget {
  /// Creates the view.
  const ServerDetailView({
    super.key,
    required this.server,
    this.embedded = false,
  });

  /// The server to show; the view re-reads it from the book so a rename is
  /// reflected without rebuilding the route.
  final SavedServer server;

  /// Whether the view lives in the two-pane layout rather than on its own
  /// route.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final current = model.book.byId(server.id) ?? server;
    final live = model.sessionServer?.id == current.id;
    final status = live
        ? model.status
        : const SessionStatus(phase: SessionPhase.idle);
    final path = status.path;
    final info = model.addressInfoFor(current);
    final samples = live ? model.latencyHistory : const <Duration>[];

    return Column(
      children: [
        TopBar(
          leading: embedded
              ? null
              : IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_rounded, size: 22),
                ),
          title: current.label,
          subtitle: shortAddress(current.address),
          showBorder: embedded,
          actions: [
            MoreMenu(
              onSelected: (value) => _onMenu(context, model, current, value),
              items: [
                menuItem(
                  context,
                  value: 'rename',
                  icon: Icons.edit_outlined,
                  label: l10n.rename,
                ),
                menuItem(
                  context,
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: l10n.delete,
                  destructive: true,
                ),
              ],
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.lg,
              0,
              DshSpace.lg,
              DshSpace.xxl,
            ),
            children: [
              const SizedBox(height: DshSpace.xs),
              _Hero(
                l10n: l10n,
                status: status,
                live: live,
                samples: samples,
                relayPing: live ? model.relayPing : null,
              ),
              const SizedBox(height: DshSpace.md),
              _Actions(server: current, live: live, status: status),
              if (status.phase == SessionPhase.failed) ...[
                const SizedBox(height: DshSpace.md),
                _FailureNote(l10n: l10n, status: status),
              ],
              SectionLabel(
                l10n.sectionKey,
                trailing: CopyIconButton(
                  text: current.publicKey,
                  copiedMessage: l10n.copied,
                  tooltip: l10n.copyKey,
                ),
              ),
              Panel(
                padding: const EdgeInsets.fromLTRB(
                  DshSpace.md,
                  DshSpace.md,
                  DshSpace.md,
                  DshSpace.md,
                ),
                borderRadius: DshRadius.control,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      current.publicKey,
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
                      value: shortAddress(current.address),
                      mono: true,
                      trailing: CopyIconButton(
                        text: current.address,
                        copiedMessage: l10n.addressCopied,
                        tooltip: l10n.copyAddress,
                      ),
                    ),
                    DetailRow(
                      label: l10n.fieldServerKey,
                      value: info == null
                          ? l10n.notAvailable
                          : shortKey(info.publicKey),
                      mono: true,
                      valueColor: info == null ? colors.inkMuted : null,
                      trailing: info == null
                          ? null
                          : CopyIconButton(
                              text: info.publicKey,
                              copiedMessage: l10n.copied,
                              tooltip: l10n.copy,
                            ),
                    ),
                    DetailRow(
                      label: l10n.fieldRelay,
                      value: _relayText(l10n, info),
                      mono: info != null && !info.selfContained,
                      valueColor: info == null ? colors.inkMuted : null,
                    ),
                    DetailRow(
                      label: l10n.fieldPreshared,
                      value: info == null
                          ? l10n.notAvailable
                          : info.hasPresharedKey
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
                      value: '${current.tunnelPort}',
                      mono: true,
                    ),
                    DetailRow(
                      label: l10n.fieldLocalPort,
                      value: _localPortText(l10n, current, status, live),
                      mono: status.localPort != null && live,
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
          ),
        ),
      ],
    );
  }

  Future<void> _onMenu(
    BuildContext context,
    AppModel model,
    SavedServer current,
    String value,
  ) async {
    switch (value) {
      case 'rename':
        final label = await showDialog<String>(
          context: context,
          builder: (context) => _RenameDialog(initial: current.label),
        );
        if (label == null) return;
        await model.renameServer(current, label);
      case 'delete':
        final l10n = AppLocalizations.of(context);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.deleteTitle),
            content: Text(l10n.deleteBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: DshColors.of(context).danger,
                ),
                child: Text(l10n.deleteConfirm),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await model.removeServer(current);
        if (!embedded && context.mounted) Navigator.of(context).pop();
    }
  }

  static String _relayText(AppLocalizations l10n, AddressInfo? info) {
    if (info == null) return l10n.notAvailable;
    if (info.selfContained) return l10n.relayEmbedded;
    return l10n.relayRegion('${info.regionId}');
  }

  static String _localPortText(
    AppLocalizations l10n,
    SavedServer server,
    SessionStatus status,
    bool live,
  ) {
    final bound = status.localPort;
    if (live && bound != null) return '$bound';
    if (server.forwardedPort == 0) return l10n.valueAutomatic;
    return '${server.forwardedPort}';
  }
}

final class _Hero extends StatelessWidget {
  const _Hero({
    required this.l10n,
    required this.status,
    required this.live,
    required this.samples,
    required this.relayPing,
  });

  final AppLocalizations l10n;
  final SessionStatus status;
  final bool live;
  final List<Duration> samples;
  final Duration? relayPing;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final path = status.path;
    final traceState = live
        ? traceStateOf(status.phase, path)
        : TraceState.idle;
    final lastProbe = live && path != null ? formatLatency(path.latency) : '—';
    final relay = live && relayPing != null ? formatLatency(relayPing!) : '—';
    final connections = live ? '${status.activeConnections}' : '—';
    final localUri = live && status.localUri != null
        ? '${status.localUri!.host}:${status.localUri!.port}'
        : null;
    final detail = switch (status.phase) {
      SessionPhase.online when localUri != null => localUri,
      SessionPhase.online when path != null && !path.direct =>
        '${l10n.fieldRelay} · ${path.relayLabel}',
      _ => null,
    };
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  live ? statusWord(l10n, status.phase) : l10n.statusIdle,
                  style: textTheme.titleMedium?.copyWith(
                    color: live ? colors.ink : colors.inkSecondary,
                  ),
                ),
              ),
              StatusPill(phase: status.phase, path: path),
            ],
          ),
          const SizedBox(height: DshSpace.md),
          SignalTrace(
            state: traceState,
            leftLabel: l10n.traceThisDevice,
            rightLabel: l10n.traceHarness,
            meter: live ? meterReading(status.phase, path) : '—',
            caption: live
                ? pathCaption(l10n, status.phase, path)
                : l10n.neverMeasured,
            detail: detail,
          ),
          const SizedBox(height: DshSpace.md),
          const Hairline(),
          const SizedBox(height: DshSpace.sm),
          Row(
            children: [
              Expanded(
                child: _Metric(label: l10n.fieldLastProbe, value: lastProbe),
              ),
              Expanded(
                child: _Metric(label: l10n.fieldRelayPing, value: relay),
              ),
              Expanded(
                child: _Metric(
                  label: l10n.fieldConnections,
                  value: connections,
                ),
              ),
            ],
          ),
          const SizedBox(height: DshSpace.sm),
          const Hairline(),
          const SizedBox(height: DshSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  samples.isEmpty
                      ? l10n.sectionProbes
                      : l10n.probesOverTime(samples.length),
                  style: sectionLabelStyle(colors),
                ),
              ),
              if (samples.isNotEmpty)
                Text(
                  formatLatency(samples.last),
                  style: DshType.mono(size: 11, color: colors.inkMuted),
                ),
            ],
          ),
          const SizedBox(height: DshSpace.xs),
          if (samples.isEmpty)
            SizedBox(
              height: 44,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  l10n.probeEmpty,
                  style: textTheme.bodySmall?.copyWith(color: colors.inkMuted),
                ),
              ),
            )
          else
            LatencyStrip(
              samples: samples,
              color: traceColor(traceState, colors),
            ),
        ],
      ),
    );
  }
}

final class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DshType.sans(
            size: 10.5,
            weight: FontWeight.w500,
            color: colors.inkMuted,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: DshType.mono(
            size: 15,
            weight: FontWeight.w500,
            color: colors.ink,
          ),
        ),
      ],
    );
  }
}

final class _Actions extends StatelessWidget {
  const _Actions({
    required this.server,
    required this.live,
    required this.status,
  });

  final SavedServer server;
  final bool live;
  final SessionStatus status;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.read(context);
    final l10n = AppLocalizations.of(context);
    final phase = live ? status.phase : SessionPhase.idle;
    switch (phase) {
      case SessionPhase.idle:
        return FilledButton(
          onPressed: () => model.connect(server),
          child: Text(l10n.connect),
        );
      case SessionPhase.connecting:
      case SessionPhase.stopping:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: DshSpace.sm),
                    Text(statusWord(l10n, phase)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: () => model.disconnect(),
              child: Text(l10n.cancel),
            ),
          ],
        );
      case SessionPhase.online:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => BrowserScreen(server: server),
                  ),
                ),
                child: Text(l10n.openHarness),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: () => model.disconnect(),
              child: Text(l10n.disconnect),
            ),
          ],
        );
      case SessionPhase.failed:
        return Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () => model.retry(),
                child: Text(l10n.retry),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            OutlinedButton(
              onPressed: () => model.disconnect(),
              child: Text(l10n.disconnect),
            ),
          ],
        );
    }
  }
}

final class _FailureNote extends StatefulWidget {
  const _FailureNote({required this.l10n, required this.status});

  final AppLocalizations l10n;
  final SessionStatus status;

  @override
  State<_FailureNote> createState() => _FailureNoteState();
}

final class _FailureNoteState extends State<_FailureNote> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final detail = widget.status.detail;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(DshRadius.control),
        border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DshSpace.md,
          DshSpace.sm + 2,
          DshSpace.sm,
          DshSpace.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 16,
                  color: colors.danger,
                ),
                const SizedBox(width: DshSpace.xs),
                Expanded(
                  child: Text(
                    failureSentence(widget.l10n, widget.status.failure),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.ink),
                  ),
                ),
              ],
            ),
            if (detail != null && detail.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _open = !_open),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: EdgeInsets.zero,
                    foregroundColor: colors.inkSecondary,
                  ),
                  child: Text(
                    widget.l10n.failureDetailLabel,
                    style: DshType.sans(size: 12, color: colors.inkSecondary),
                  ),
                ),
              ),
              if (_open)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    detail,
                    style: DshType.mono(size: 11.5, color: colors.inkMuted),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

final class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return AlertDialog(
      title: Text(l10n.renameTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        style: DshType.sans(size: 15, color: colors.ink),
        decoration: InputDecoration(labelText: l10n.renameFieldLabel),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.save)),
      ],
    );
  }
}
