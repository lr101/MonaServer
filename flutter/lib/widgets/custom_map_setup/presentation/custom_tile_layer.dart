import 'dart:async';
import 'dart:ui' as ui;

import 'package:buff_lisa/widgets/custom_map_setup/presentation/web_tile_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:material_ui/material_ui.dart';

const ColorFilter _darkMapTileFilter = ColorFilter.matrix(<double>[
  0.6462,
  -1.2690,
  -0.4372,
  0,
  292,
  -0.2738,
  -0.3490,
  -0.4372,
  0,
  300,
  -0.2738,
  -1.2690,
  0.4828,
  0,
  314,
  0,
  0,
  0,
  1,
  0,
]);

const ColorFilter _lightMapTileFilter = ColorFilter.matrix(<double>[
  0.902,
  0.082,
  0.016,
  0,
  3,
  0.042,
  0.942,
  0.016,
  0,
  3,
  0.042,
  0.082,
  0.876,
  0,
  4,
  0,
  0,
  0,
  1,
  0,
]);

TileUpdateTransformer _createWebTileUpdateTransformer() {
  Timer? zoomTimer;
  Timer? panTimer;
  TileUpdateEvent? pendingZoomEvent;
  TileUpdateEvent? pendingPanEvent;
  int? lastLoadedZoom;

  return StreamTransformer<TileUpdateEvent, TileUpdateEvent>.fromHandlers(
    handleData: (event, sink) {
      if (event.wasTriggeredByTap()) return;

      final targetZoom = event.zoom.round();
      final isZoomTransition =
          lastLoadedZoom != null && targetZoom != lastLoadedZoom;

      if (isZoomTransition) {
        pendingPanEvent = null;
        panTimer?.cancel();
        panTimer = null;
        pendingZoomEvent = event;
        zoomTimer?.cancel();
        zoomTimer = Timer(const Duration(milliseconds: 110), () {
          zoomTimer = null;
          final toEmit = pendingZoomEvent;
          pendingZoomEvent = null;
          if (toEmit != null) {
            lastLoadedZoom = toEmit.zoom.round();
            sink.add(toEmit);
          }
        });
        return;
      }

      if (zoomTimer != null) {
        pendingZoomEvent = event;
        return;
      }

      if (panTimer == null) {
        lastLoadedZoom = targetZoom;
        sink.add(event);
        panTimer = Timer(const Duration(milliseconds: 90), () {
          panTimer = null;
          final trailing = pendingPanEvent;
          pendingPanEvent = null;
          if (trailing != null) {
            lastLoadedZoom = trailing.zoom.round();
            sink.add(trailing);
          }
        });
      } else {
        pendingPanEvent = event;
      }
    },
    handleDone: (sink) {
      zoomTimer?.cancel();
      panTimer?.cancel();
      sink.close();
    },
  );
}

class CustomTileLayer extends StatefulWidget {
  const CustomTileLayer({super.key});

  @override
  State<CustomTileLayer> createState() => _CustomTileLayerState();
}

class _CustomTileLayerState extends State<CustomTileLayer> {
  late final TileProvider _tileProvider = kIsWeb
      ? createWebTileProvider()
      : FMTCTileProvider(
          stores: const {'tileStore': BrowseStoreStrategy.readUpdateCreate},
        );

  late final TileUpdateTransformer _tileUpdateTransformer = kIsWeb
      ? _createWebTileUpdateTransformer()
      : TileUpdateTransformers.ignoreTapEvents;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorFilter = isDark ? _darkMapTileFilter : _lightMapTileFilter;
    return TileLayer(
      tileProvider: _tileProvider,
      tileUpdateTransformer: _tileUpdateTransformer,
      tileDisplay: kIsWeb
          ? const TileDisplay.instantaneous()
          : const TileDisplay.fadeIn(),
      panBuffer: kIsWeb ? 0 : 1,
      keepBuffer: kIsWeb ? 4 : 2,
      urlTemplate: "https://map.lr-projects.de/tile/{z}/{x}/{y}.png",
      tileBuilder: (context, tileWidget, tile) {
        if (tile.loadError && tile.errorImage != null) {
          return tileWidget;
        }
        final animation = tile.animation;
        if (animation != null && !tile.readyToDisplay) {
          return AnimatedBuilder(
            animation: animation,
            builder: (context, _) => CustomPaint(
              painter: _ColorFilteredTilePainter(
                image: tile.imageInfo?.image,
                colorFilter: colorFilter,
                opacity: animation.value,
              ),
            ),
          );
        }
        return CustomPaint(
          painter: _ColorFilteredTilePainter(
            image: tile.imageInfo?.image,
            colorFilter: colorFilter,
            opacity: tile.opacity,
          ),
        );
      },
    );
  }
}

class _ColorFilteredTilePainter extends CustomPainter {
  const _ColorFilteredTilePainter({
    required this.image,
    required this.colorFilter,
    required this.opacity,
  });

  final ui.Image? image;
  final ColorFilter colorFilter;
  final double opacity;

  static final Paint _darkOpaquePaint = Paint()
    ..colorFilter = _darkMapTileFilter
    ..filterQuality = FilterQuality.low;

  static final Paint _lightOpaquePaint = Paint()
    ..colorFilter = _lightMapTileFilter
    ..filterQuality = FilterQuality.low;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null || opacity <= 0) return;
    final Paint paint;
    if (opacity >= 1.0 && identical(colorFilter, _darkMapTileFilter)) {
      paint = _darkOpaquePaint;
    } else if (opacity >= 1.0 && identical(colorFilter, _lightMapTileFilter)) {
      paint = _lightOpaquePaint;
    } else {
      paint = Paint()
        ..colorFilter = colorFilter
        ..filterQuality = FilterQuality.low;
      if (opacity < 1.0) {
        paint.color = Color.fromRGBO(255, 255, 255, opacity);
      }
    }
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(-0.5, -0.5, size.width + 1.0, size.height + 1.0),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ColorFilteredTilePainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.colorFilter != colorFilter ||
      oldDelegate.opacity != opacity;
}
