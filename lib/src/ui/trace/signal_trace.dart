// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'dart:math' as math;

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// What the wire is doing.
enum TraceState {
  /// No tunnel.
  idle,

  /// The tunnel is being brought up.
  connecting,

  /// A direct path between the two ends.
  direct,

  /// A path through a relay.
  relayed,

  /// The tunnel failed.
  failed,
}

/// The app's one memorable element: the wire between this device and the
/// harness, with the latency written on it. It is solid when the packets go
/// straight across, dashed and amber when they take a relay detour.
final class SignalTrace extends StatefulWidget {
  /// Creates the trace.
  const SignalTrace({
    super.key,
    required this.state,
    required this.leftLabel,
    required this.rightLabel,
    required this.meter,
    required this.caption,
    this.detail,
  });

  /// What the wire is doing.
  final TraceState state;

  /// The label over the left end, e.g. `THIS DEVICE`.
  final String leftLabel;

  /// The label over the right end, e.g. `HARNESS`.
  final String rightLabel;

  /// The figure in the plate on the wire, e.g. `12 ms`.
  final String meter;

  /// The sentence under the wire.
  final String caption;

  /// A quieter second line, e.g. the relay region or the peer endpoint.
  final String? detail;

  @override
  State<SignalTrace> createState() => _SignalTraceState();
}

final class _SignalTraceState extends State<SignalTrace>
    with TickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: DshMotion.trace,
    value: 1,
  );
  late final AnimationController _march = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.state == TraceState.connecting) _march.repeat();
  }

  @override
  void didUpdateWidget(SignalTrace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasOnline =
        oldWidget.state == TraceState.direct ||
        oldWidget.state == TraceState.relayed;
    final isOnline =
        widget.state == TraceState.direct || widget.state == TraceState.relayed;
    if (isOnline && !wasOnline) {
      _draw.forward(from: 0);
    }
    if (widget.state == TraceState.connecting) {
      if (!_march.isAnimating) _march.repeat();
    } else if (_march.isAnimating) {
      _march.stop();
      _march.value = 0;
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    _march.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _NodeLabel(text: widget.leftLabel, colors: colors),
            ),
            const SizedBox(width: DshSpace.md),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.rightLabel,
                  style: DshType.sans(
                    size: 10.5,
                    weight: FontWeight.w500,
                    color: colors.inkMuted,
                    height: 1.2,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(width: DshSpace.xxs + 2),
                SizedBox(
                  width: 16,
                  child: CustomPaint(
                    painter: _WhaleGlyphPainter(color: colors.inkMuted),
                    size: const Size(16, 12),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: DshSpace.xs),
        SizedBox(
          height: 34,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_draw, _march]),
                  builder: (context, _) => CustomPaint(
                    painter: _TracePainter(
                      state: widget.state,
                      progress: _draw.value,
                      march: _march.value,
                      colors: colors,
                    ),
                  ),
                ),
              ),
              _MeterPlate(
                text: widget.meter,
                state: widget.state,
                colors: colors,
              ),
            ],
          ),
        ),
        const SizedBox(height: DshSpace.xs + 2),
        Text(
          widget.caption,
          style: textTheme.bodyMedium?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (widget.detail != null && widget.detail!.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            widget.detail!,
            style: DshType.mono(size: 11.5, color: colors.inkMuted),
          ),
        ],
      ],
    );
  }
}

final class _NodeLabel extends StatelessWidget {
  const _NodeLabel({required this.text, required this.colors});

  final String text;
  final DshColors colors;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: DshType.sans(
      size: 10.5,
      weight: FontWeight.w500,
      color: colors.inkMuted,
      height: 1.2,
      letterSpacing: 1.1,
    ),
  );
}

final class _MeterPlate extends StatelessWidget {
  const _MeterPlate({
    required this.text,
    required this.state,
    required this.colors,
  });

  final String text;
  final TraceState state;
  final DshColors colors;

  @override
  Widget build(BuildContext context) {
    final color = traceColor(state, colors);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DshSpace.sm + 2,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(DshRadius.chip),
        border: Border.all(
          color: state == TraceState.relayed
              ? color.withValues(alpha: 0.5)
              : colors.hairline,
        ),
      ),
      child: Text(
        text,
        style: DshType.mono(
          size: 15,
          weight: FontWeight.w500,
          color: color,
          height: 1.15,
        ),
      ),
    );
  }
}

/// The wire state that matches a session snapshot.
TraceState traceStateOf(SessionPhase phase, TunnelPath? path) =>
    switch (phase) {
      SessionPhase.idle => TraceState.idle,
      SessionPhase.connecting || SessionPhase.stopping => TraceState.connecting,
      SessionPhase.failed => TraceState.failed,
      SessionPhase.online =>
        path != null && !path.direct ? TraceState.relayed : TraceState.direct,
    };

/// The colour of the wire for [state].
Color traceColor(TraceState state, DshColors colors) => switch (state) {
  TraceState.direct => colors.ink,
  TraceState.relayed => colors.relay,
  TraceState.connecting => colors.inkSecondary,
  TraceState.failed => colors.danger,
  TraceState.idle => colors.inkMuted,
};

final class _TracePainter extends CustomPainter {
  const _TracePainter({
    required this.state,
    required this.progress,
    required this.march,
    required this.colors,
  });

  final TraceState state;
  final double progress;
  final double march;
  final DshColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final left = 10.0;
    final right = size.width - 10;
    if (right <= left) return;
    final color = traceColor(state, colors);
    final dashed = state != TraceState.direct;
    final paint = Paint()
      ..color = color
      ..strokeWidth = state == TraceState.direct ? 1.6 : 1.4
      ..strokeCap = StrokeCap.round;

    final drawn = left + (right - left) * progress.clamp(0.0, 1.0).toDouble();
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, drawn, size.height));
    if (dashed) {
      final dash = switch (state) {
        TraceState.failed => 6.0,
        TraceState.connecting => 3.0,
        _ => 4.0,
      };
      final gap = switch (state) {
        TraceState.failed => 6.0,
        _ => 4.5,
      };
      final period = dash + gap;
      final offset = state == TraceState.connecting
          ? (march * period) % period
          : 0.0;
      var x = left + offset;
      while (x < right) {
        final end = math.min(x + dash, right);
        canvas.drawLine(Offset(x, y), Offset(end, y), paint);
        x += period;
      }
    } else {
      canvas.drawLine(Offset(left, y), Offset(right, y), paint);
    }
    canvas.restore();

    // The ends are part of the wire, but only once it has started to draw.
    final endAlpha = (progress * 1.6).clamp(0.0, 1.0).toDouble();
    if (endAlpha > 0.02) {
      final dot = Paint()..color = color.withValues(alpha: endAlpha);
      canvas.drawCircle(Offset(left, y), 3, dot);
      if (progress > 0.98) canvas.drawCircle(Offset(right, y), 3, dot);
    }
  }

  @override
  bool shouldRepaint(_TracePainter oldDelegate) =>
      oldDelegate.state != state ||
      oldDelegate.progress != progress ||
      oldDelegate.march != march ||
      oldDelegate.colors != colors;
}

/// A compact version of the wire for list rows: two ends, one line.
final class MiniTrace extends StatelessWidget {
  /// Creates the mini trace.
  const MiniTrace({
    super.key,
    required this.state,
    this.width = 54,
    this.height = 12,
  });

  /// What the wire is doing.
  final TraceState state;

  /// The width.
  final double width;

  /// The height.
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _MiniTracePainter(state: state, colors: colors),
      ),
    );
  }
}

final class _MiniTracePainter extends CustomPainter {
  const _MiniTracePainter({required this.state, required this.colors});

  final TraceState state;
  final DshColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final left = 4.0;
    final right = size.width - 4;
    final color = traceColor(state, colors);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    if (state == TraceState.direct) {
      canvas.drawLine(Offset(left, y), Offset(right, y), paint);
    } else {
      var x = left;
      const period = 8.0;
      while (x < right) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 3.5, right), y),
          paint,
        );
        x += period;
      }
    }
    final dot = Paint()..color = color;
    canvas.drawCircle(Offset(left, y), 2.2, dot);
    canvas.drawCircle(Offset(right, y), 2.2, dot);
  }

  @override
  bool shouldRepaint(_MiniTracePainter oldDelegate) =>
      oldDelegate.state != state || oldDelegate.colors != colors;
}

/// The whale as a tiny painted glyph, so the trace's right end needs no SVG.
final class _WhaleGlyphPainter extends CustomPainter {
  const _WhaleGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeJoin = StrokeJoin.round;
    final w = size.width;
    final h = size.height;
    final body = Path()
      ..moveTo(w * 0.86, h * 0.28)
      ..cubicTo(w * 0.74, h * 0.02, w * 0.28, h * 0.04, w * 0.14, h * 0.34)
      ..cubicTo(w * 0.02, h * 0.62, w * 0.22, h * 0.94, w * 0.52, h * 0.92)
      ..cubicTo(w * 0.72, h * 0.9, w * 0.82, h * 0.78, w * 0.88, h * 0.62);
    canvas.drawPath(body, paint);
    final tail = Path()
      ..moveTo(w * 0.86, h * 0.28)
      ..lineTo(w * 0.98, h * 0.12)
      ..moveTo(w * 0.86, h * 0.28)
      ..lineTo(w * 0.96, h * 0.4);
    canvas.drawPath(tail, paint);
    canvas.drawCircle(Offset(w * 0.74, h * 0.44), 1.1, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_WhaleGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}
