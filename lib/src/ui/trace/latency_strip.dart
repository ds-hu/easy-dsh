// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// The latency history as a short strip: one line, a faint area under it, the
/// newest reading as a dot. It is the only secondary chart in the app.
final class LatencyStrip extends StatelessWidget {
  /// Creates the strip.
  const LatencyStrip({
    super.key,
    required this.samples,
    required this.color,
    this.height = 44,
  });

  /// The probes, oldest first.
  final List<Duration> samples;

  /// The line colour, which follows the path state.
  final Color color;

  /// The height of the drawing area.
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _StripPainter(
          samples: samples,
          color: color,
          hairline: colors.hairline,
        ),
      ),
    );
  }
}

final class _StripPainter extends CustomPainter {
  const _StripPainter({
    required this.samples,
    required this.color,
    required this.hairline,
  });

  final List<Duration> samples;
  final Color color;
  final Color hairline;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final baseline = size.height - 1;
    canvas.drawLine(
      Offset(0, baseline),
      Offset(size.width, baseline),
      Paint()
        ..color = hairline
        ..strokeWidth = 1,
    );
    if (samples.length < 2) return;

    final values = [for (final sample in samples) sample.inMicroseconds / 1000];
    var lowest = values.reduce(math.min);
    var highest = values.reduce(math.max);
    if ((highest - lowest).abs() < 1) {
      highest += 1;
      lowest -= 1;
    }
    final span = highest - lowest;
    const top = 6.0;
    const bottom = 6.0;
    final usable = size.height - top - bottom;
    final step = size.width / (values.length - 1);

    final points = <Offset>[
      for (var index = 0; index < values.length; index++)
        Offset(
          index * step,
          top + usable * (1 - (values[index] - lowest) / span),
        ),
    ];

    final fill = Path()..moveTo(points.first.dx, baseline);
    for (final point in points) {
      fill.lineTo(point.dx, point.dy);
    }
    fill
      ..lineTo(points.last.dx, baseline)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.1));

    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      line.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(points.last, 2.4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_StripPainter oldDelegate) =>
      oldDelegate.samples != samples ||
      oldDelegate.color != color ||
      oldDelegate.hairline != hairline;
}
