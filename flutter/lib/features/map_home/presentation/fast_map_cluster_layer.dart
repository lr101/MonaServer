import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/features/map_home/data/pin_cluster_index.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker_content.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/map_marker_bitmaps.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

sealed class MapClusterHit {
  const MapClusterHit();
}

final class MapPinHit extends MapClusterHit {
  const MapPinHit(this.pin);
  final PinEntity pin;
}

final class MapClusterBubbleHit extends MapClusterHit {
  const MapClusterBubbleHit({required this.pins, required this.center});
  final List<PinEntity> pins;
  final LatLng center;
}

class _ResolvedGroupPinVisual {
  const _ResolvedGroupPinVisual({
    required this.design,
    required this.imageBytes,
  });

  final MapPinDesign design;
  final Uint8List imageBytes;

  @override
  bool operator ==(Object other) =>
      other is _ResolvedGroupPinVisual &&
      other.design == design &&
      identical(other.imageBytes, imageBytes);

  @override
  int get hashCode => Object.hash(design, identityHashCode(imageBytes));
}

class FastMapClusterLayer extends ConsumerStatefulWidget {
  const FastMapClusterLayer({
    super.key,
    required this.clusterIndex,
    required this.selectedPinId,
    required this.onPinTap,
    required this.onClusterTap,
  });

  final PinClusterIndex clusterIndex;
  final String? selectedPinId;
  final ValueChanged<PinEntity> onPinTap;
  final void Function(List<PinEntity> pins, LatLng center) onClusterTap;

  static MapClusterHit? hitTest({
    required PinClusterIndex clusterIndex,
    required String? selectedPinId,
    required MapCamera camera,
    required Offset localPosition,
  }) {
    if (clusterIndex.isEmpty) return null;
    final zoom = camera.zoom.ceil().clamp(
      clusterIndex.minZoom,
      clusterIndex.maxZoom,
    );
    final worldSize = camera.crs.scale(camera.zoom);
    final origin = camera.pixelOrigin;
    final excludedPinIndex = clusterIndex.indexOfPinId(selectedPinId);
    final excludedEntryIndex = excludedPinIndex >= 0
        ? clusterIndex.entryIndexForPin(zoom, excludedPinIndex)
        : -1;

    final local = _toCameraLocal(localPosition, camera);
    final pixelPoint = local + origin;

    const padPx = 64.0;
    final minNx = (pixelPoint.dx - padPx) / worldSize;
    final maxNx = (pixelPoint.dx + padPx) / worldSize;
    final minNy = (pixelPoint.dy - padPx) / worldSize;
    final maxNy = (pixelPoint.dy + padPx) / worldSize;

    MapClusterHit? bestPinHit;
    double bestPinDistSq = double.infinity;
    MapClusterHit? bestClusterHit;
    double bestClusterDistSq = double.infinity;

    const pinHalfW = CustomMarkerContent.markerHitTargetWidth / 2;
    const pinH = CustomMarkerContent.markerHitTargetHeight;
    const bubbleHalf = clusterBubbleHitSize / 2;

    void checkWorldShift(double worldShift) {
      final shiftNorm = worldShift / worldSize;
      clusterIndex.visitVisible(
        zoom: zoom,
        minNx: minNx - shiftNorm,
        maxNx: maxNx - shiftNorm,
        minNy: minNy,
        maxNy: maxNy,
        visit: (entry) {
          final isAffected = entry.index == excludedEntryIndex;
          final effectiveCount = isAffected ? entry.count - 1 : entry.count;
          if (effectiveCount <= 0) return;

          if (effectiveCount == 1) {
            final pin = isAffected
                ? clusterIndex.remainingPinInPair(zoom, entry, excludedPinIndex)
                : clusterIndex.pins[entry.singlePinIndex];
            if (pin == null) return;
            final sx = entry.nx * worldSize + worldShift - origin.dx;
            final sy = entry.ny * worldSize - origin.dy;
            if (local.dx >= sx - pinHalfW &&
                local.dx <= sx + pinHalfW &&
                local.dy >= sy - pinH &&
                local.dy <= sy) {
              final dx = local.dx - sx;
              final dy = local.dy - (sy - pinH / 2);
              final distSq = dx * dx + dy * dy;
              if (distSq < bestPinDistSq) {
                bestPinDistSq = distSq;
                bestPinHit = MapPinHit(pin);
              }
            }
          } else {
            final sx = entry.nx * worldSize + worldShift - origin.dx;
            final sy = entry.ny * worldSize - origin.dy;
            if (local.dx >= sx - bubbleHalf &&
                local.dx <= sx + bubbleHalf &&
                local.dy >= sy - bubbleHalf &&
                local.dy <= sy + bubbleHalf) {
              final dx = local.dx - sx;
              final dy = local.dy - sy;
              final distSq = dx * dx + dy * dy;
              if (distSq < bestClusterDistSq) {
                bestClusterDistSq = distSq;
                final pins = clusterIndex.pinsInEntry(
                  zoom,
                  entry,
                  excludedPinIndex: excludedPinIndex,
                );
                bestClusterHit = MapClusterBubbleHit(
                  pins: pins,
                  center: clusterIndex.latLngForNormalized(entry.nx, entry.ny),
                );
              }
            }
          }
        },
      );
    }

    checkWorldShift(0);
    if (camera.crs.replicatesWorldLongitude && worldSize > 0) {
      if (minNx < 0) checkWorldShift(-worldSize);
      if (maxNx > 1) checkWorldShift(worldSize);
    }

    return bestClusterHit ?? bestPinHit;
  }

  static Offset _toCameraLocal(Offset viewportPoint, MapCamera camera) {
    if (camera.rotationRad == 0) return viewportPoint;
    final offset =
        camera.size.center(Offset.zero) -
        camera.nonRotatedSize.center(Offset.zero);
    return camera.rotatePoint(
          camera.nonRotatedSize.center(Offset.zero),
          viewportPoint,
        ) +
        offset;
  }

  @override
  ConsumerState<FastMapClusterLayer> createState() =>
      _FastMapClusterLayerState();
}

class _FastMapClusterLayerState extends ConsumerState<FastMapClusterLayer> {
  int _bitmapRevision = 0;
  bool _repaintScheduled = false;

  void _onBitmapReady() {
    if (!mounted || _repaintScheduled) return;
    _repaintScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _repaintScheduled = false;
      if (mounted) {
        setState(() => _bitmapRevision++);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final clusterIndex = widget.clusterIndex;
    final defaultBytes = ref.read(defaultErrorImageProvider);

    final groupVisuals = <String, _ResolvedGroupPinVisual>{};
    for (final groupId in clusterIndex.distinctGroupIds) {
      final group = ref.watch(groupMetadataProvider(groupId)).value;
      final style = group?.pinStyle ?? 'classic';
      final catalog = style == 'classic'
          ? null
          : ref.watch(groupPinDesignCatalogProvider(groupId)).value;
      final design = MapPinDesign.forCatalog(catalog, style);
      final bytes =
          ref.watch(groupProfilePictureSmallByIdProvider(groupId)).value ??
          defaultBytes;
      groupVisuals[groupId] = _ResolvedGroupPinVisual(
        design: design,
        imageBytes: bytes,
      );
    }
    final fallbackVisual = _ResolvedGroupPinVisual(
      design: MapPinDesign.forStyle('classic'),
      imageBytes: defaultBytes,
    );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryContainer = theme.colorScheme.primaryContainer;
    final bubbleTextStyle = DefaultTextStyle.of(context).style
        .merge(clusterBubbleTextStyle);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    return _FastMapClusterCanvas(
      clusterIndex: clusterIndex,
      selectedPinId: widget.selectedPinId,
      groupVisuals: groupVisuals,
      fallbackVisual: fallbackVisual,
      isDark: isDark,
      primaryContainer: primaryContainer,
      bubbleTextStyle: bubbleTextStyle,
      textScaler: textScaler,
      textDirection: textDirection,
      devicePixelRatio: devicePixelRatio,
      bitmapRevision: _bitmapRevision,
      onBitmapReady: _onBitmapReady,
      onPinTap: widget.onPinTap,
      onClusterTap: widget.onClusterTap,
    );
  }
}

class _FastMapClusterCanvas extends StatelessWidget {
  const _FastMapClusterCanvas({
    required this.clusterIndex,
    required this.selectedPinId,
    required this.groupVisuals,
    required this.fallbackVisual,
    required this.isDark,
    required this.primaryContainer,
    required this.bubbleTextStyle,
    required this.textScaler,
    required this.textDirection,
    required this.devicePixelRatio,
    required this.bitmapRevision,
    required this.onBitmapReady,
    required this.onPinTap,
    required this.onClusterTap,
  });

  final PinClusterIndex clusterIndex;
  final String? selectedPinId;
  final Map<String, _ResolvedGroupPinVisual> groupVisuals;
  final _ResolvedGroupPinVisual fallbackVisual;
  final bool isDark;
  final Color primaryContainer;
  final TextStyle bubbleTextStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final double devicePixelRatio;
  final int bitmapRevision;
  final VoidCallback onBitmapReady;
  final ValueChanged<PinEntity> onPinTap;
  final void Function(List<PinEntity> pins, LatLng center) onClusterTap;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: CustomPaint(
        size: camera.size,
        isComplex: true,
        willChange: true,
        painter: _FastMapClusterPainter(
          camera: camera,
          clusterIndex: clusterIndex,
          selectedPinId: selectedPinId,
          groupVisuals: groupVisuals,
          fallbackVisual: fallbackVisual,
          isDark: isDark,
          primaryContainer: primaryContainer,
          bubbleTextStyle: bubbleTextStyle,
          textScaler: textScaler,
          textDirection: textDirection,
          devicePixelRatio: devicePixelRatio,
          bitmapRevision: bitmapRevision,
          onBitmapReady: onBitmapReady,
          onPinTap: onPinTap,
          onClusterTap: onClusterTap,
        ),
      ),
    );
  }
}

class _FastMapClusterPainter extends CustomPainter {
  _FastMapClusterPainter({
    required this.camera,
    required this.clusterIndex,
    required this.selectedPinId,
    required this.groupVisuals,
    required this.fallbackVisual,
    required this.isDark,
    required this.primaryContainer,
    required this.bubbleTextStyle,
    required this.textScaler,
    required this.textDirection,
    required this.devicePixelRatio,
    required this.bitmapRevision,
    required this.onBitmapReady,
    required this.onPinTap,
    required this.onClusterTap,
  });

  final MapCamera camera;
  final PinClusterIndex clusterIndex;
  final String? selectedPinId;
  final Map<String, _ResolvedGroupPinVisual> groupVisuals;
  final _ResolvedGroupPinVisual fallbackVisual;
  final bool isDark;
  final Color primaryContainer;
  final TextStyle bubbleTextStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final double devicePixelRatio;
  final int bitmapRevision;
  final VoidCallback onBitmapReady;
  final ValueChanged<PinEntity> onPinTap;
  final void Function(List<PinEntity> pins, LatLng center) onClusterTap;

  static final Paint _bitmapPaint = Paint()..filterQuality = FilterQuality.low;

  void _forEachVisibleItem(
    Size size,
    void Function(PinEntity pin, double sx, double sy) onPin,
    void Function(PinClusterEntry entry, int count, double sx, double sy)
    onCluster,
  ) {
    if (clusterIndex.isEmpty) return;
    final zoom = camera.zoom.ceil().clamp(
      clusterIndex.minZoom,
      clusterIndex.maxZoom,
    );
    final worldSize = camera.crs.scale(camera.zoom);
    if (worldSize <= 0) return;

    final origin = camera.pixelOrigin;
    final excludedPinIndex = clusterIndex.indexOfPinId(selectedPinId);
    final excludedEntryIndex = excludedPinIndex >= 0
        ? clusterIndex.entryIndexForPin(zoom, excludedPinIndex)
        : -1;

    const padPx = 80.0;
    final minPx = origin.dx - padPx;
    final maxPx = origin.dx + size.width + padPx;
    final minPy = origin.dy - padPx;
    final maxPy = origin.dy + size.height + padPx;

    final minNx = minPx / worldSize;
    final maxNx = maxPx / worldSize;
    final minNy = minPy / worldSize;
    final maxNy = maxPy / worldSize;

    void visitWorld(double worldShift) {
      final shiftNorm = worldShift / worldSize;
      clusterIndex.visitVisible(
        zoom: zoom,
        minNx: minNx - shiftNorm,
        maxNx: maxNx - shiftNorm,
        minNy: minNy,
        maxNy: maxNy,
        visit: (entry) {
          final isAffected = entry.index == excludedEntryIndex;
          final effectiveCount = isAffected ? entry.count - 1 : entry.count;
          if (effectiveCount <= 0) return;

          final sx = entry.nx * worldSize + worldShift - origin.dx;
          final sy = entry.ny * worldSize - origin.dy;

          if (effectiveCount == 1) {
            final pin = isAffected
                ? clusterIndex.remainingPinInPair(zoom, entry, excludedPinIndex)
                : clusterIndex.pins[entry.singlePinIndex];
            if (pin != null) {
              onPin(pin, sx, sy);
            }
          } else {
            onCluster(entry, effectiveCount, sx, sy);
          }
        },
      );
    }

    visitWorld(0);
    if (camera.crs.replicatesWorldLongitude) {
      for (
        var shift = -worldSize;
        maxPx - shift >= 0 && minNx < 0;
        shift -= worldSize
      ) {
        visitWorld(shift);
        if (minPx - shift > worldSize) break;
      }
      for (
        var shift = worldSize;
        minPx - shift <= worldSize && maxNx > 1;
        shift += worldSize
      ) {
        visitWorld(shift);
        if (maxPx - shift < 0) break;
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (clusterIndex.isEmpty) return;

    const pinW = CustomMarkerContent.markerWidth;
    const pinH = CustomMarkerContent.markerHeight;
    const pinMargin = MapMarkerBitmaps.pinMargin;
    const pinHalfW = pinW / 2;

    final deferredClusters = <(int count, double sx, double sy)>[];

    _forEachVisibleItem(
      size,
      (pin, sx, sy) {
        final visual = groupVisuals[pin.groupId] ?? fallbackVisual;
        final bitmap = _pinBitmapFor(visual, pin.isGone);
        if (bitmap == null) return;
        canvas.drawImageRect(
          bitmap,
          Rect.fromLTWH(
            0,
            0,
            bitmap.width.toDouble(),
            bitmap.height.toDouble(),
          ),
          Rect.fromLTWH(
            sx - pinHalfW - pinMargin,
            sy - pinH - pinMargin,
            pinW + pinMargin * 2,
            pinH + pinMargin * 2,
          ),
          _bitmapPaint,
        );
      },
      (entry, count, sx, sy) {
        deferredClusters.add((count, sx, sy));
      },
    );

    for (var i = 0; i < deferredClusters.length; i++) {
      final (count, sx, sy) = deferredClusters[i];
      MapMarkerBitmaps.paintBubble(
        canvas,
        center: Offset(sx, sy),
        count: count,
        primaryContainer: primaryContainer,
        textStyle: bubbleTextStyle,
        textScaler: textScaler,
        textDirection: textDirection,
        devicePixelRatio: devicePixelRatio,
        bitmapPaint: _bitmapPaint,
      );
    }
  }

  ui.Image? _pinBitmapFor(_ResolvedGroupPinVisual visual, bool isGone) {
    final bitmap = MapMarkerBitmaps.pin(
      imageBytes: visual.imageBytes,
      design: visual.design,
      isGone: isGone,
      isDark: isDark,
      devicePixelRatio: devicePixelRatio,
      onReady: onBitmapReady,
    );
    if (bitmap != null) return bitmap;
    if (!identical(visual.imageBytes, fallbackVisual.imageBytes)) {
      return MapMarkerBitmaps.pin(
        imageBytes: fallbackVisual.imageBytes,
        design: visual.design,
        isGone: isGone,
        isDark: isDark,
        devicePixelRatio: devicePixelRatio,
        onReady: onBitmapReady,
      );
    }
    return null;
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => _buildSemantics;

  List<CustomPainterSemantics> _buildSemantics(Size size) {
    if (clusterIndex.isEmpty) return const [];
    final zoom = camera.zoom.ceil().clamp(
      clusterIndex.minZoom,
      clusterIndex.maxZoom,
    );
    final excludedPinIndex = clusterIndex.indexOfPinId(selectedPinId);
    const pinHalfW = CustomMarkerContent.markerHitTargetWidth / 2;
    const pinH = CustomMarkerContent.markerHitTargetHeight;
    final viewport = Offset.zero & size;
    final semantics = <CustomPainterSemantics>[];

    _forEachVisibleItem(
      size,
      (pin, sx, sy) {
        final rect = Rect.fromLTWH(
          sx - pinHalfW,
          sy - pinH,
          CustomMarkerContent.markerHitTargetWidth,
          pinH,
        );
        if (!viewport.overlaps(rect)) return;
        final visual = groupVisuals[pin.groupId] ?? fallbackVisual;
        semantics.add(
          CustomPainterSemantics(
            key: ValueKey('map-pin-${pin.pinId}'),
            rect: rect,
            properties: SemanticsProperties(
              button: true,
              image: true,
              textDirection: textDirection,
              label: pinMarkerSemanticsLabel(
                isGone: pin.isGone,
                design: visual.design,
              ),
              onTap: () => onPinTap(pin),
            ),
          ),
        );
      },
      (entry, count, sx, sy) {
        final rect = Rect.fromCenter(
          center: Offset(sx, sy),
          width: clusterBubbleHitSize,
          height: clusterBubbleHitSize,
        );
        if (!viewport.overlaps(rect)) return;
        semantics.add(
          CustomPainterSemantics(
            key: ValueKey('map-cluster-$zoom-${entry.index}'),
            rect: rect,
            properties: SemanticsProperties(
              button: true,
              textDirection: textDirection,
              label: count == 1 ? 'Show 1 pin' : 'Show $count pins',
              onTap: () {
                final pins = clusterIndex.pinsInEntry(
                  zoom,
                  entry,
                  excludedPinIndex: excludedPinIndex,
                );
                if (pins.isNotEmpty) {
                  onClusterTap(
                    pins,
                    clusterIndex.latLngForNormalized(entry.nx, entry.ny),
                  );
                }
              },
            ),
          ),
        );
      },
    );
    return semantics;
  }

  @override
  bool shouldRepaint(_FastMapClusterPainter oldDelegate) =>
      oldDelegate.camera != camera ||
      !identical(oldDelegate.clusterIndex, clusterIndex) ||
      oldDelegate.selectedPinId != selectedPinId ||
      oldDelegate.isDark != isDark ||
      oldDelegate.primaryContainer != primaryContainer ||
      oldDelegate.devicePixelRatio != devicePixelRatio ||
      oldDelegate.bitmapRevision != bitmapRevision ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.textDirection != textDirection ||
      !_mapsEqual(oldDelegate.groupVisuals, groupVisuals);

  static bool _mapsEqual(
    Map<String, _ResolvedGroupPinVisual> a,
    Map<String, _ResolvedGroupPinVisual> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }
}
