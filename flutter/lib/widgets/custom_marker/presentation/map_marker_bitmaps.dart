import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker_content.dart';
import 'package:material_ui/material_ui.dart';

/// Pre-rendered bitmaps for map pins and cluster bubbles.
///
/// The cluster layer rebuilds, relays out and repaints every visible marker
/// on each frame of a pan or zoom. Painting the pin widgets directly means a
/// path shadow, a path clip, an outline and a filtered image per pin per
/// frame, and two blurred shadows per cluster bubble. That cost grows with the
/// number of visible items and made dense maps stutter. Each distinct pin or
/// bubble is therefore painted once into a device-resolution image, and the
/// map draws only that image afterwards.
class MapMarkerBitmaps {
  MapMarkerBitmaps._();

  /// Extra space around the marker box so shadows are not cut off.
  static const double pinMargin = 4;

  /// Bubble bitmaps cover the full 80×80 cluster slot around the 48×48
  /// touch target, which leaves room for the blurred shadows.
  static const double bubbleMargin = 16;

  static const int _maxEntries = 256;

  static final _decoded = _Lru<Uint8List, ui.Image>(_maxEntries);
  static final _decoding = <Uint8List, Future<void>>{};
  static final _failed = Expando<bool>('map-marker-decode-failed');
  static final _pins = _Lru<_PinBitmapKey, ui.Image>(_maxEntries);
  static final _bubbles = _Lru<_BubbleBitmapKey, ui.Image>(_maxEntries);
  static final _bubbleBackgrounds = _Lru<_BubbleBackgroundKey, ui.Image>(16);
  static final _bubbleLabels = _Lru<_BubbleLabelKey, _CachedBubbleLabel>(
    _maxEntries,
  );

  /// Returns the pin bitmap if the group image is already decoded. Otherwise
  /// it starts decoding, calls [onReady] when done and returns null, so the
  /// caller can show the regular widget meanwhile.
  static ui.Image? pin({
    required Uint8List imageBytes,
    required MapPinDesign design,
    required bool isGone,
    required bool isDark,
    required double devicePixelRatio,
    required VoidCallback onReady,
  }) {
    final key = _PinBitmapKey(
      imageBytes: imageBytes,
      shape: design.shape,
      bodyColor: design.bodyColor,
      outlineColor: design.outlineColor,
      outlineWidth: design.outlineWidth,
      imageZoom: design.imageZoom,
      badge: design.badge,
      isGone: isGone,
      isDark: isDark,
      devicePixelRatio: devicePixelRatio,
    );
    final cached = _pins[key];
    if (cached != null) return cached;

    final image = _decoded[imageBytes];
    if (image == null) {
      if (_failed[imageBytes] == true) return null;
      _decoding
          .putIfAbsent(imageBytes, () => _decode(imageBytes))
          .then((_) => onReady());
      return null;
    }

    const size = Size(
      CustomMarkerContent.markerWidth,
      CustomMarkerContent.markerHeight,
    );
    return _pins[key] = _record(size, pinMargin, devicePixelRatio, (canvas) {
      paintMapPin(
        canvas,
        size,
        design: design,
        image: image,
        isGone: isGone,
        isDark: isDark,
      );
    });
  }

  /// Returns the cluster bubble bitmap for [count].
  static ui.Image bubble({
    required int count,
    required Color primaryContainer,
    required TextStyle textStyle,
    required TextScaler textScaler,
    required TextDirection textDirection,
    required double devicePixelRatio,
  }) {
    final _BubbleBitmapKey key = (
      count: count,
      primaryContainer: primaryContainer,
      textStyle: textStyle,
      textScaler: textScaler,
      textDirection: textDirection,
      devicePixelRatio: devicePixelRatio,
    );
    return _bubbles[key] ??= _record(
      const Size.square(clusterBubbleHitSize),
      bubbleMargin,
      devicePixelRatio,
      (canvas) => paintClusterBubble(
        canvas,
        count: count,
        primaryContainer: primaryContainer,
        textStyle: textStyle,
        textScaler: textScaler,
        textDirection: textDirection,
      ),
    );
  }

  /// Paints a cluster bubble centered at [center] using one shared pre-rendered
  /// background bitmap (circle + border + blurred shadows) and a cached
  /// [TextPainter] for [count].
  ///
  /// Unlike [bubble], showing a brand-new cluster count during rapid zooming
  /// never triggers a synchronous `Picture.toImageSync` GPU FBO allocation or
  /// shadow blur pass.
  static void paintBubble(
    Canvas canvas, {
    required Offset center,
    required int count,
    required Color primaryContainer,
    required TextStyle textStyle,
    required TextScaler textScaler,
    required TextDirection textDirection,
    required double devicePixelRatio,
    required Paint bitmapPaint,
  }) {
    final bgKey = (
      primaryContainer: primaryContainer,
      devicePixelRatio: devicePixelRatio,
    );
    final bg = _bubbleBackgrounds[bgKey] ??= _record(
      const Size.square(clusterBubbleHitSize),
      bubbleMargin,
      devicePixelRatio,
      (c) => _paintClusterBubbleBackground(
        c,
        primaryContainer: primaryContainer,
        textDirection: textDirection,
      ),
    );

    const half = clusterBubbleHitSize / 2;
    canvas.drawImageRect(
      bg,
      Rect.fromLTWH(0, 0, bg.width.toDouble(), bg.height.toDouble()),
      Rect.fromLTWH(
        center.dx - half - bubbleMargin,
        center.dy - half - bubbleMargin,
        clusterBubbleHitSize + bubbleMargin * 2,
        clusterBubbleHitSize + bubbleMargin * 2,
      ),
      bitmapPaint,
    );

    final labelKey = (
      count: count,
      textStyle: textStyle,
      textScaler: textScaler,
      textDirection: textDirection,
    );
    var label = _bubbleLabels[labelKey];
    if (label == null) {
      final painter = TextPainter(
        text: TextSpan(text: count.toString(), style: textStyle),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      const available = _clusterBubbleDiameter - 2 * 2 - 2 * 3;
      final fit = math.min(
        1.0,
        math.min(available / painter.width, available / painter.height),
      );
      label = _CachedBubbleLabel(painter, fit);
      final evicted = _bubbleLabels.putAndReturnEvicted(labelKey, label);
      evicted?.painter.dispose();
    }

    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..scale(label.fit)
      ..translate(-label.painter.width / 2, -label.painter.height / 2);
    label.painter.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @visibleForTesting
  static void clear() {
    _decoded.clear();
    _decoding.clear();
    _pins.clear();
    _bubbles.clear();
    _bubbleBackgrounds.clear();
    for (final label in _bubbleLabels.values) {
      label.painter.dispose();
    }
    _bubbleLabels.clear();
  }

  static Future<void> _decode(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      _decoded[bytes] = frame.image;
    } catch (_) {
      _failed[bytes] = true;
    } finally {
      _decoding.remove(bytes);
    }
  }

  static ui.Image _record(
    Size size,
    double margin,
    double devicePixelRatio,
    void Function(Canvas canvas) paint,
  ) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(devicePixelRatio)
      ..translate(margin, margin);
    paint(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      ((size.width + margin * 2) * devicePixelRatio).ceil(),
      ((size.height + margin * 2) * devicePixelRatio).ceil(),
    );
    picture.dispose();
    return image;
  }
}

/// Paints the same pin as [PinMarkerImage] at [size] (which must keep the
/// 48:56 marker aspect ratio) with [image] as the group picture.
void paintMapPin(
  Canvas canvas,
  Size size, {
  required MapPinDesign design,
  required ui.Image image,
  required bool isGone,
  required bool isDark,
}) {
  final scale = math.min(size.width / 48, size.height / 56).clamp(0.0, 1.0);
  final width = 48 * scale;
  final height = 56 * scale;
  final effectiveOutlineWidth = design.outlineWidth <= 0
      ? 2.0
      : math.max(design.outlineWidth, 2.0);
  final strokeWidth = math.max(effectiveOutlineWidth * scale, 2.0);
  final outlineColor =
      design.outlineWidth <= 0 ||
          (isDark && design.outlineColor.computeLuminance() < 0.35)
      ? Colors.white.withValues(alpha: 0.92)
      : design.outlineColor;
  final pathSize = Size(width - strokeWidth, height - strokeWidth);
  final pinPath = mapPinPath(
    pathSize,
    design.shape,
  ).shift(Offset(strokeWidth / 2, strokeWidth / 2));

  canvas.drawShadow(
    pinPath,
    Colors.black.withValues(alpha: .3),
    3 * (width / 48),
    true,
  );

  canvas
    ..save()
    ..clipPath(pinPath);
  final colorFilter = isGone ? pinGoneColorFilter : null;
  if (design.shape == 'circle') {
    final rect = mapPinCircleRect(pathSize)
        .shift(Offset(strokeWidth / 2, strokeWidth / 2));
    canvas.clipPath(Path()..addOval(rect));
    paintImage(
      canvas: canvas,
      rect: rect,
      image: image,
      fit: BoxFit.cover,
      colorFilter: colorFilter,
      filterQuality: FilterQuality.medium,
    );
  } else {
    final center = Offset(width / 2, height / 2);
    canvas
      ..translate(center.dx, center.dy)
      ..scale(design.imageZoom)
      ..translate(-center.dx, -center.dy);
    paintImage(
      canvas: canvas,
      rect: Offset.zero & Size(width, height),
      image: image,
      fit: BoxFit.cover,
      colorFilter: colorFilter,
      filterQuality: FilterQuality.medium,
    );
  }
  canvas.restore();

  if (strokeWidth > 0) {
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  if (design.badge != 'none') {
    final iconSize = 10 * scale;
    final diameter = iconSize + 4 * scale;
    final center = Offset(
      width - 1 * scale - diameter / 2,
      3 * scale + diameter / 2,
    );
    canvas.drawCircle(
      center,
      diameter / 2,
      Paint()..color = design.outlineColor,
    );
    canvas.drawCircle(
      center,
      diameter / 2 - 0.5,
      Paint()
        ..color = design.bodyColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    _paintIcon(
      canvas,
      switch (design.badge) {
        'star' => Icons.star,
        'sun' => Icons.wb_sunny,
        'leaf' => Icons.eco,
        _ => Icons.auto_awesome,
      },
      center,
      iconSize,
      design.bodyColor,
    );
  }

  if (isGone) {
    final headDiameter = math.min(
      width * (design.shape == 'circle' ? .9 : .88),
      height * (design.shape == 'circle' ? .82 : .72),
    );
    final headCenterY = switch (design.shape) {
      'circle' => height - headDiameter / 2 - scale,
      'shield' => height * .36,
      _ => height * .34,
    };
    final overlayDiameter = headDiameter * .64;
    final left = (width - overlayDiameter) / 2 + overlayDiameter - 10 * scale;
    final top =
        headCenterY - overlayDiameter / 2 + overlayDiameter - 10 * scale;
    final iconSize = 11 * scale;
    final radius = iconSize / 2 + scale;
    final center = Offset(left + radius, top + radius);
    canvas.drawCircle(center, radius, Paint()..color = Colors.black54);
    _paintIcon(
      canvas,
      Icons.remove_circle_outline,
      center,
      iconSize,
      Colors.white,
    );
  }
}

/// Size of the cluster bubble touch target.
const double clusterBubbleHitSize = 48;
const double _clusterBubbleDiameter = 34;

void _paintClusterBubbleBackground(
  Canvas canvas, {
  required Color primaryContainer,
  required TextDirection textDirection,
}) {
  const inset = (clusterBubbleHitSize - _clusterBubbleDiameter) / 2;
  final decoration = clusterBubbleDecoration(primaryContainer);
  final boxPainter = decoration.createBoxPainter();
  boxPainter.paint(
    canvas,
    const Offset(inset, inset),
    ImageConfiguration(
      size: const Size.square(_clusterBubbleDiameter),
      textDirection: textDirection,
    ),
  );
  boxPainter.dispose();
}

/// Paints the map cluster bubble inside a [clusterBubbleHitSize] square.
void paintClusterBubble(
  Canvas canvas, {
  required int count,
  required Color primaryContainer,
  required TextStyle textStyle,
  required TextScaler textScaler,
  required TextDirection textDirection,
}) {
  _paintClusterBubbleBackground(
    canvas,
    primaryContainer: primaryContainer,
    textDirection: textDirection,
  );

  final painter = TextPainter(
    text: TextSpan(text: count.toString(), style: textStyle),
    textDirection: textDirection,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  // Same as the scale-down FittedBox inside the bubble's 2px border and 3px
  // padding.
  const available = _clusterBubbleDiameter - 2 * 2 - 2 * 3;
  final fit = math.min(
    1.0,
    math.min(available / painter.width, available / painter.height),
  );
  canvas
    ..save()
    ..translate(clusterBubbleHitSize / 2, clusterBubbleHitSize / 2)
    ..scale(fit)
    ..translate(-painter.width / 2, -painter.height / 2);
  painter.paint(canvas, Offset.zero);
  canvas.restore();
  painter.dispose();
}

/// Decoration of the orange cluster bubble.
BoxDecoration clusterBubbleDecoration(Color primaryContainer) => BoxDecoration(
  shape: BoxShape.circle,
  color: primaryContainer == const Color(0xFFE88F1D)
      ? const Color(0xFFF29A2E)
      : primaryContainer,
  border: Border.all(color: Colors.white, width: 2),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.28),
      blurRadius: 8,
      offset: const Offset(0, 3),
    ),
    BoxShadow(
      color: primaryContainer.withValues(alpha: 0.25),
      blurRadius: 4,
      offset: const Offset(0, 1),
    ),
  ],
);

/// Text style of the number on a cluster bubble.
const TextStyle clusterBubbleTextStyle = TextStyle(
  fontSize: 14.0,
  fontWeight: FontWeight.w800,
  color: Color(0xFF1F160A),
  fontFeatures: [FontFeature.tabularFigures()],
);

void _paintIcon(
  Canvas canvas,
  IconData icon,
  Offset center,
  double size,
  Color color,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        inherit: false,
        color: color,
        fontSize: size,
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, center - Offset(painter.width / 2, painter.height / 2));
  painter.dispose();
}

/// Draws a cached marker bitmap over its layout box plus [margin].
class MarkerBitmapPainter extends CustomPainter {
  const MarkerBitmapPainter(this.image, {required this.margin});

  final ui.Image image;
  final double margin;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(
        -margin,
        -margin,
        size.width + margin * 2,
        size.height + margin * 2,
      ),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(MarkerBitmapPainter oldDelegate) =>
      !identical(oldDelegate.image, image) || oldDelegate.margin != margin;
}

/// Cluster bubble drawn from a cached bitmap.
class MapClusterBubble extends StatelessWidget {
  const MapClusterBubble({super.key, required this.count, this.onTap});

  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final image = MapMarkerBitmaps.bubble(
      count: count,
      primaryContainer: Theme.of(context).colorScheme.primaryContainer,
      textStyle: DefaultTextStyle.of(context).style
          .merge(clusterBubbleTextStyle),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    return Align(
      child: Semantics(
        button: true,
        label: count == 1 ? 'Show 1 pin' : 'Show $count pins',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: CustomPaint(
            size: const Size.square(clusterBubbleHitSize),
            painter: MarkerBitmapPainter(
              image,
              margin: MapMarkerBitmaps.bubbleMargin,
            ),
          ),
        ),
      ),
    );
  }
}

class _PinBitmapKey {
  const _PinBitmapKey({
    required this.imageBytes,
    required this.shape,
    required this.bodyColor,
    required this.outlineColor,
    required this.outlineWidth,
    required this.imageZoom,
    required this.badge,
    required this.isGone,
    required this.isDark,
    required this.devicePixelRatio,
  });

  final Uint8List imageBytes;
  final String shape;
  final Color bodyColor;
  final Color outlineColor;
  final double outlineWidth;
  final double imageZoom;
  final String badge;
  final bool isGone;
  final bool isDark;
  final double devicePixelRatio;

  @override
  bool operator ==(Object other) =>
      other is _PinBitmapKey &&
      identical(other.imageBytes, imageBytes) &&
      other.shape == shape &&
      other.bodyColor == bodyColor &&
      other.outlineColor == outlineColor &&
      other.outlineWidth == outlineWidth &&
      other.imageZoom == imageZoom &&
      other.badge == badge &&
      other.isGone == isGone &&
      other.isDark == isDark &&
      other.devicePixelRatio == devicePixelRatio;

  @override
  int get hashCode => Object.hash(
    identityHashCode(imageBytes),
    shape,
    bodyColor,
    outlineColor,
    outlineWidth,
    imageZoom,
    badge,
    isGone,
    isDark,
    devicePixelRatio,
  );
}

typedef _BubbleBitmapKey = ({
  int count,
  Color primaryContainer,
  TextStyle textStyle,
  TextScaler textScaler,
  TextDirection textDirection,
  double devicePixelRatio,
});

typedef _BubbleBackgroundKey = ({
  Color primaryContainer,
  double devicePixelRatio,
});

typedef _BubbleLabelKey = ({
  int count,
  TextStyle textStyle,
  TextScaler textScaler,
  TextDirection textDirection,
});

class _CachedBubbleLabel {
  const _CachedBubbleLabel(this.painter, this.fit);

  final TextPainter painter;
  final double fit;
}

/// Small insertion-ordered cache. Evicted images are left to the garbage
/// collector because a painter may still be drawing them this frame.
class _Lru<K, V> {
  _Lru(this.capacity);

  final int capacity;
  final _map = <K, V>{};

  Iterable<V> get values => _map.values;

  V? operator [](K key) {
    final value = _map.remove(key);
    if (value != null) _map[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    putAndReturnEvicted(key, value);
  }

  V? putAndReturnEvicted(K key, V value) {
    _map
      ..remove(key)
      ..[key] = value;
    V? evicted;
    while (_map.length > capacity) {
      evicted = _map.remove(_map.keys.first);
    }
    return evicted;
  }

  void clear() => _map.clear();
}
