// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';

/// The harness mark: the DeepSeek Harness whale, taken from the official
/// desktop icon (MIT licensed, see NOTICE) and tinted to the page.
final class WhaleMark extends StatelessWidget {
  /// Creates the mark.
  const WhaleMark({super.key, this.size = 22, this.color});

  /// The width in logical pixels; the height follows the viewBox.
  final double size;

  /// The tint; defaults to the page's ink.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SvgPicture.asset(
      'assets/brand/whale.svg',
      width: size,
      height: size * 620 / 830,
      colorFilter: ColorFilter.mode(color ?? colors.ink, BlendMode.srcIn),
      semanticsLabel: AppLocalizations.of(context).appName,
    );
  }
}

/// The empty state's illustration: a dashed line leaving a dot and fading
/// out, the other end not here yet.
final class WaitingTrace extends StatelessWidget {
  /// Creates the illustration.
  const WaitingTrace({super.key, this.width = 208, this.height = 30});

  /// Its width.
  final double width;

  /// Its height.
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _WaitingTracePainter(
          start: colors.inkSecondary,
          dash: colors.inkMuted.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}

final class _WaitingTracePainter extends CustomPainter {
  const _WaitingTracePainter({required this.start, required this.dash});

  final Color start;
  final Color dash;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final dot = Paint()..color = start;
    canvas.drawCircle(Offset(4, y), 3, dot);
    final line = Paint()
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    const dashLength = 3.0;
    const gap = 6.0;
    var x = 16.0;
    while (x < size.width) {
      final t = (x / size.width).clamp(0.0, 1.0);
      line.color = Color.lerp(start, dash, t)!;
      canvas.drawLine(
        Offset(x, y),
        Offset((x + dashLength).clamp(0.0, size.width).toDouble(), y),
        line,
      );
      x += dashLength + gap;
    }
  }

  @override
  bool shouldRepaint(_WaitingTracePainter oldDelegate) =>
      oldDelegate.start != start || oldDelegate.dash != dash;
}

/// A small breathing dot for a live connection.
final class LiveDot extends StatefulWidget {
  /// Creates the dot.
  const LiveDot({
    super.key,
    required this.color,
    this.size = 7,
    this.pulse = true,
  });

  /// The dot's colour.
  final Color color;

  /// The dot's diameter.
  final double size;

  /// Whether a quiet halo breathes around it.
  final bool pulse;

  @override
  State<LiveDot> createState() => _LiveDotState();
}

final class _LiveDotState extends State<LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _controller.repeat();
  }

  @override
  void didUpdateWidget(LiveDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulse && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.pulse && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    return SizedBox(
      width: size * 2.4,
      height: size * 2.4,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t = _controller.value;
          return CustomPaint(
            painter: _DotPainter(
              color: widget.color,
              size: size,
              haloRadius: size * (0.7 + t * 1.2),
              haloOpacity: widget.pulse ? (1 - t) * 0.35 : 0,
            ),
          );
        },
      ),
    );
  }
}

final class _DotPainter extends CustomPainter {
  const _DotPainter({
    required this.color,
    required this.size,
    required this.haloRadius,
    required this.haloOpacity,
  });

  final Color color;
  final double size;
  final double haloRadius;
  final double haloOpacity;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final center = canvasSize.center(Offset.zero);
    if (haloOpacity > 0) {
      canvas.drawCircle(
        center,
        haloRadius,
        Paint()..color = color.withValues(alpha: haloOpacity),
      );
    }
    canvas.drawCircle(center, size / 2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DotPainter oldDelegate) =>
      oldDelegate.haloRadius != haloRadius ||
      oldDelegate.haloOpacity != haloOpacity ||
      oldDelegate.color != color;
}
