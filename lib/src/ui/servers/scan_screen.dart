// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../theme/tokens.dart';

/// The camera scanner. Returns the first QR payload it reads.
final class ScanScreen extends StatefulWidget {
  /// Creates the scanner.
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

final class _ScanScreenState extends State<ScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
    autoStart: true,
  );
  bool _handled = false;
  bool _torch = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.trim().isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(value.trim());
        return;
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torch = !_torch);
    } on Object {
      // A camera without a torch simply does not toggle.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _detect,
            errorBuilder: (context, error) {
              if (error.errorCode == MobileScannerErrorCode.permissionDenied) {
                return _ErrorPane(message: l10n.scanPermission);
              }
              return _ErrorPane(message: l10n.scanNoCamera);
            },
          ),
          IgnorePointer(
            child: CustomPaint(
              painter: _ScanOverlayPainter(color: colors.hairline),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: DshSpace.xs),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: l10n.close,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      l10n.scanTitle,
                      style: DshType.sans(
                        size: 14,
                        weight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: _toggleTorch,
                      tooltip: l10n.scanTorch,
                      icon: Icon(
                        _torch
                            ? Icons.flash_on_rounded
                            : Icons.flash_off_rounded,
                        color: _torch ? colors.accent : Colors.white,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DshSpace.xxl),
                  child: Text(
                    l10n.scanHint,
                    textAlign: TextAlign.center,
                    style: DshType.sans(
                      size: 13,
                      color: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
                ),
                const SizedBox(height: DshSpace.xxl + DshSpace.sm),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _ErrorPane extends StatelessWidget {
  const _ErrorPane({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFF0A0D0C),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(DshSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              color: Colors.white54,
              size: 32,
            ),
            const SizedBox(height: DshSpace.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: DshType.sans(size: 14, color: Colors.white70),
            ),
          ],
        ),
      ),
    ),
  );
}

final class _ScanOverlayPainter extends CustomPainter {
  const _ScanOverlayPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide.clamp(0.0, 420.0).toDouble() * 0.68;
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    final scrim = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(18)))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(scrim, Paint()..color = const Color(0x99000000));
    final corner = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const length = 26.0;
    const radius = 18.0;
    final path = Path()
      ..moveTo(rect.left, rect.top + radius + length)
      ..lineTo(rect.left, rect.top + radius)
      ..arcToPoint(
        Offset(rect.left + radius, rect.top),
        radius: const Radius.circular(radius),
      )
      ..lineTo(rect.left + radius + length, rect.top)
      ..moveTo(rect.right - radius - length, rect.top)
      ..lineTo(rect.right - radius, rect.top)
      ..arcToPoint(
        Offset(rect.right, rect.top + radius),
        radius: const Radius.circular(radius),
      )
      ..lineTo(rect.right, rect.top + radius + length)
      ..moveTo(rect.right, rect.bottom - radius - length)
      ..lineTo(rect.right, rect.bottom - radius)
      ..arcToPoint(
        Offset(rect.right - radius, rect.bottom),
        radius: const Radius.circular(radius),
      )
      ..lineTo(rect.right - radius - length, rect.bottom)
      ..moveTo(rect.left + radius + length, rect.bottom)
      ..lineTo(rect.left + radius, rect.bottom)
      ..arcToPoint(
        Offset(rect.left, rect.bottom - radius),
        radius: const Radius.circular(radius),
      )
      ..lineTo(rect.left, rect.bottom - radius - length);
    canvas.drawPath(path, corner);
  }

  @override
  bool shouldRepaint(_ScanOverlayPainter oldDelegate) =>
      oldDelegate.color != color;
}
