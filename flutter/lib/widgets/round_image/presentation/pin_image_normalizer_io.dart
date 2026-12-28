import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

Future<Uint8List?> normalizePinImageBytes(Uint8List bytes) =>
    compute(normalizePinImageDart, bytes);

Uint8List? normalizePinImageDart(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final image = img.bakeOrientation(decoded);

  const targetWidth = 720;
  const targetHeight = 960;
  const targetRatio = targetWidth / targetHeight;
  final currentRatio = image.width / image.height;

  late final int cropWidth;
  late final int cropHeight;
  late final int offsetX;
  late final int offsetY;
  if (currentRatio > targetRatio) {
    cropWidth = (image.height * targetRatio).round();
    cropHeight = image.height;
    offsetX = (image.width - cropWidth) ~/ 2;
    offsetY = 0;
  } else {
    cropWidth = image.width;
    cropHeight = (image.width / targetRatio).round();
    offsetX = 0;
    offsetY = (image.height - cropHeight) ~/ 2;
  }

  var normalized = img.copyCrop(
    image,
    x: offsetX,
    y: offsetY,
    width: cropWidth,
    height: cropHeight,
  );
  if (normalized.width != targetWidth || normalized.height != targetHeight) {
    normalized = img.copyResize(
      normalized,
      width: targetWidth,
      height: targetHeight,
    );
  }

  return Uint8List.fromList(img.encodeJpg(normalized, quality: 80));
}
