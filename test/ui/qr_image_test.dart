// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:typed_data';

import 'package:easy_dsh/src/ui/assistants/qr_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

void main() {
  const address = 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b';

  test('decodes an address from a QR image', () {
    expect(decodeQrFromBytes(_qrPng(address)), address);
  });

  test('reports an image without a code', () {
    final noise = img.Image(width: 64, height: 64);
    img.fill(noise, color: img.ColorRgb8(255, 255, 255));
    final bytes = Uint8List.fromList(img.encodePng(noise));
    expect(
      () => decodeQrFromBytes(bytes),
      throwsA(
        isA<QrImageException>().having(
          (error) => error.problem,
          'problem',
          QrImageProblem.noCode,
        ),
      ),
    );
  });

  test('reports bytes that are not an image', () {
    expect(
      () => decodeQrFromBytes(Uint8List.fromList([1, 2, 3, 4])),
      throwsA(
        isA<QrImageException>().having(
          (error) => error.problem,
          'problem',
          QrImageProblem.unreadable,
        ),
      ),
    );
  });
}

/// Renders [text] as a QR code PNG, the way the harness panel shows it.
Uint8List _qrPng(String text) {
  final code = Encoder.encode(text, ErrorCorrectionLevel.m);
  final matrix = code.matrix!;
  const scale = 6;
  const quiet = 4;
  final side = (matrix.width + quiet * 2) * scale;
  final image = img.Image(width: side, height: side);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  final black = img.ColorRgb8(0, 0, 0);
  for (var y = 0; y < matrix.height; y++) {
    for (var x = 0; x < matrix.width; x++) {
      if (matrix.get(x, y) != 1) continue;
      final left = (x + quiet) * scale;
      final top = (y + quiet) * scale;
      img.fillRect(
        image,
        x1: left,
        y1: top,
        x2: left + scale - 1,
        y2: top + scale - 1,
        color: black,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}
