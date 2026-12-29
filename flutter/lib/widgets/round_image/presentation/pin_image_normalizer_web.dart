import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/widgets/round_image/presentation/pin_image_normalizer_io.dart';
import 'package:web/web.dart' as web;

Future<Uint8List?> normalizePinImageBytes(Uint8List bytes) async {
  web.ImageBitmap? bitmap;
  try {
    final blob = web.Blob(<JSAny>[bytes.toJS].toJS);
    bitmap = await web.window.createImageBitmap(blob).toDart;
    final srcWidth = bitmap.width;
    final srcHeight = bitmap.height;
    if (srcWidth <= 0 || srcHeight <= 0) {
      return normalizePinImageDart(bytes);
    }

    const targetWidth = 720;
    const targetHeight = 960;
    const targetRatio = targetWidth / targetHeight;
    final currentRatio = srcWidth / srcHeight;

    final double cropWidth;
    final double cropHeight;
    final double offsetX;
    final double offsetY;
    if (currentRatio > targetRatio) {
      cropWidth = srcHeight * targetRatio;
      cropHeight = srcHeight.toDouble();
      offsetX = (srcWidth - cropWidth) / 2;
      offsetY = 0;
    } else {
      cropWidth = srcWidth.toDouble();
      cropHeight = srcWidth / targetRatio;
      offsetX = 0;
      offsetY = (srcHeight - cropHeight) / 2;
    }

    final canvas = web.HTMLCanvasElement()
      ..width = targetWidth
      ..height = targetHeight;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx == null) {
      return normalizePinImageDart(bytes);
    }
    ctx.drawImage(
      bitmap,
      offsetX,
      offsetY,
      cropWidth,
      cropHeight,
      0,
      0,
      targetWidth.toDouble(),
      targetHeight.toDouble(),
    );

    final completer = Completer<web.Blob?>();
    canvas.toBlob(
      (web.Blob? result) {
        if (!completer.isCompleted) completer.complete(result);
      }.toJS,
      'image/jpeg',
      0.80.toJS,
    );
    final outBlob = await completer.future;
    if (outBlob == null) {
      return normalizePinImageDart(bytes);
    }
    final buffer = await outBlob.arrayBuffer().toDart;
    final encoded = buffer.toDart.asUint8List();
    if (encoded.isEmpty) {
      return normalizePinImageDart(bytes);
    }
    return encoded;
  } catch (error, stack) {
    reportFailure(FailureSite.cameraCapture, error, stack);
    return normalizePinImageDart(bytes);
  } finally {
    bitmap?.close();
  }
}
