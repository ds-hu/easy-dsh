// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Why a QR image could not become an address.
enum QrImageProblem {
  /// The file was not an image this build can read.
  unreadable,

  /// The image held no QR code the reader could decode.
  noCode,
}

/// Thrown when an image cannot provide an address.
final class QrImageException implements Exception {
  /// Creates the exception.
  const QrImageException(this.problem);

  /// What went wrong.
  final QrImageProblem problem;

  @override
  String toString() => 'QrImageException(${problem.name})';
}

/// Asks for an image and decodes the first QR code in it. Returns null when
/// the file picker was dismissed.
///
/// Desktop has no camera scanner; this is how a QR code gets in there.
Future<String?> pickAndDecodeQr() async {
  const typeGroup = XTypeGroup(
    label: 'images',
    extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif', 'heic'],
    mimeTypes: ['image/*'],
  );
  final file = await openFile(acceptedTypeGroups: const [typeGroup]);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return decodeQrFromBytes(bytes);
}

/// Decodes the first QR code in [bytes].
///
/// Throws [QrImageException] when the image is unreadable or has no code.
String decodeQrFromBytes(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) throw const QrImageException(QrImageProblem.unreadable);
  final pixels = Int32List(image.width * image.height);
  var index = 0;
  for (final pixel in image) {
    pixels[index++] =
        (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt();
  }
  try {
    final bitmap = BinaryBitmap(
      HybridBinarizer(RGBLuminanceSource(image.width, image.height, pixels)),
    );
    return QRCodeReader().decode(bitmap).text;
  } on ReaderException {
    throw const QrImageException(QrImageProblem.noCode);
  }
}
