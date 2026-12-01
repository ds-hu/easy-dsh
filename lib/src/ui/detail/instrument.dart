// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/local_controller.dart';
import '../../local/runtime.dart';
import '../../theme/tokens.dart';
import '../assistants/local_status.dart';
import '../format.dart';
import '../local/local_format.dart';
import '../trace/latency_strip.dart';
import '../trace/signal_trace.dart';
import '../widgets/brand.dart';
import '../widgets/controls.dart';
import '../widgets/surface.dart';

/// The instrument for a plugin assistant: the wire, its live figure, the last
/// probe, the relay ping and the splices the forwarder is carrying.
final class PluginInstrument extends StatelessWidget {
  /// Creates the instrument.
  const PluginInstrument({
    super.key,
    required this.status,
    required this.live,
    required this.samples,
    required this.relayPing,
  });

  /// The session snapshot; idle when this assistant is not the live one.
  final SessionStatus status;

  /// Whether this assistant owns the live session.
  final bool live;

  /// The probes so far, oldest first.
  final List<Duration> samples;

  /// The latest relay round trip, while relayed.
  final Duration? relayPing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final path = status.path;
    final localUri = live && status.localUri != null
        ? '${status.localUri!.host}:${status.localUri!.port}'
        : null;
    String? detail;
    if (status.phase == SessionPhase.online) {
      if (localUri != null) {
        detail = localUri;
      } else if (path != null && !path.direct) {
        detail = '${l10n.fieldRelay} · ${path.relayLabel}';
      }
    }
    return _TraceInstrument(
      status: status,
      live: live,
      samples: samples,
      detail: detail,
      metrics: [
        _Metric(
          label: l10n.fieldLastProbe,
          value: live && path != null ? formatLatency(path.latency) : '—',
        ),
        _Metric(
          label: l10n.fieldRelayPing,
          value: live && relayPing != null ? formatLatency(relayPing!) : '—',
        ),
        _Metric(
          label: l10n.fieldConnections,
          value: live ? '${status.activeConnections}' : '—',
        ),
      ],
    );
  }
}

/// The slim instrument for a direct assistant: the HTTP round trip to the
/// origin is the path, so the wire means exactly what it means for a tunnel,
/// just without relay or forwarder figures.
final class DirectInstrument extends StatelessWidget {
  /// Creates the instrument.
  const DirectInstrument({
    super.key,
    required this.status,
    required this.live,
    required this.samples,
    required this.origin,
  });

  /// The session snapshot; idle when this assistant is not the live one.
  final SessionStatus status;

  /// Whether this assistant owns the live session.
  final bool live;

  /// The probes so far, oldest first.
  final List<Duration> samples;

  /// The origin `dsh web` serves, for the quiet line under the wire.
  final Uri origin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final path = status.path;
    return _TraceInstrument(
      status: status,
      live: live,
      samples: samples,
      detail: directDisplay(origin),
      metrics: [
        _Metric(
          label: l10n.fieldLastProbe,
          value: live && path != null ? formatLatency(path.latency) : '—',
        ),
      ],
    );
  }
}

/// The status hero of the one local deployment: its phase, its versions and,
/// while it runs, the same wire as everywhere else.
final class LocalInstrument extends StatelessWidget {
  /// Creates the instrument.
  const LocalInstrument({
    super.key,
    required this.controller,
    required this.status,
    required this.live,
  });

  /// The local environment's controller, when this build attached one.
  final LocalController? controller;

  /// The session snapshot; idle when the local assistant is not connected.
  final SessionStatus status;

  /// Whether the local assistant owns the live session.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final phase = controller?.phase;
    final running = controller?.running ?? false;
    final starting = phase == LocalPhase.starting;
    // While the server starts, the headline names the real step instead of a
    // generic "Starting": the PRoot boot is the long part, and the user can see
    // it progress rather than wonder whether the tap registered.
    final word = starting
        ? localStartStageWord(l10n, controller?.startStage)
        : localStatusWord(l10n, phase);
    final startDetail = starting ? controller?.startDetail : null;
    final wordColor = localStatusColor(colors, phase);
    final versions = controller?.versions ?? const LocalVersions();
    final server = controller?.server;
    final configuredPort = controller?.config.port ?? 0;
    final path = status.path;
    final traceState = live
        ? traceStateOf(status.phase, path)
        : TraceState.idle;
    final detail = live && status.localUri != null
        ? '${status.localUri!.host}:${status.localUri!.port}'
        : server == null
        ? null
        : '${server.uri.host}:${server.port}';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              LiveDot(color: wordColor, size: 6, pulse: running || live),
              const SizedBox(width: DshSpace.xs),
              Expanded(
                child: Text(
                  word,
                  style: textTheme.titleMedium?.copyWith(color: wordColor),
                ),
              ),
              if (live)
                StatusPill(phase: status.phase, path: path, local: true),
            ],
          ),
          if (startDetail != null && startDetail.trim().isNotEmpty) ...[
            const SizedBox(height: DshSpace.xxs),
            Text(
              startDetail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DshType.mono(size: 11, color: colors.inkMuted),
            ),
          ],
          const SizedBox(height: DshSpace.md),
          SignalTrace(
            state: traceState,
            leftLabel: l10n.traceThisDevice,
            rightLabel: l10n.traceHarness,
            // The local Harness has no wire to measure: its meter names where
            // it runs, and its caption never claims a latency.
            meter: live && status.isOnline ? l10n.pathLocal : '—',
            caption: live
                ? status.isOnline
                      ? l10n.localTraceCaption
                      : localPathCaption(l10n, status.phase)
                : l10n.localBody,
            detail: detail,
          ),
          const SizedBox(height: DshSpace.md),
          const Hairline(),
          const SizedBox(height: DshSpace.sm),
          Row(
            children: [
              Expanded(
                child: _Metric(
                  label: l10n.fieldDsh,
                  value: versions.dsh ?? '—',
                ),
              ),
              Expanded(
                child: _Metric(
                  label: l10n.fieldNode,
                  value: versions.node ?? '—',
                ),
              ),
              Expanded(
                child: _Metric(
                  label: l10n.fieldPort,
                  value: server != null
                      ? '${server.port}'
                      : configuredPort == 0
                      ? l10n.localPortAutomatic
                      : '$configuredPort',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The shared body of the two remote instruments: the status line, the wire,
/// the metric row and the probe strip.
final class _TraceInstrument extends StatelessWidget {
  const _TraceInstrument({
    required this.status,
    required this.live,
    required this.samples,
    required this.metrics,
    this.detail,
  });

  final SessionStatus status;
  final bool live;
  final List<Duration> samples;
  final List<Widget> metrics;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final path = status.path;
    final traceState = live
        ? traceStateOf(status.phase, path)
        : TraceState.idle;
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
            children: [for (final metric in metrics) Expanded(child: metric)],
          ),
          const SizedBox(height: DshSpace.sm),
          const Hairline(),
          const SizedBox(height: DshSpace.sm),
          ProbeHistory(samples: samples, color: traceColor(traceState, colors)),
        ],
      ),
    );
  }
}

/// The probe label and either the latency strip or the waiting line.
final class ProbeHistory extends StatelessWidget {
  /// Creates the history block.
  const ProbeHistory({super.key, required this.samples, required this.color});

  /// The probes, oldest first.
  final List<Duration> samples;

  /// The line colour, which follows the path state.
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
          LatencyStrip(samples: samples, color: color),
      ],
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
