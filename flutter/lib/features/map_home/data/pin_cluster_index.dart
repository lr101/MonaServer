import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

class PinClusterEntry {
  const PinClusterEntry({
    required this.index,
    required this.nx,
    required this.ny,
    required this.count,
    required this.singlePinIndex,
    required this.pinStart,
    required this.pinLength,
  });

  final int index;

  final double nx;

  final double ny;

  final int count;

  final int singlePinIndex;

  final int pinStart;

  final int pinLength;

  bool get isCluster => count > 1;
}

class _ZoomLevelData {
  const _ZoomLevelData({
    required this.entries,
    required this.flatPinIndices,
    required this.entryIndexByPin,
  });

  final List<PinClusterEntry> entries;

  final Int32List flatPinIndices;

  final Int32List entryIndexByPin;
}

class _WorkingCluster {
  _WorkingCluster({
    required this.seedX,
    required this.seedY,
    required this.sumNx,
    required this.sumNy,
    required this.count,
    required this.pinIndices,
  });

  final double seedX;
  final double seedY;
  double sumNx;
  double sumNy;
  int count;
  final List<int> pinIndices;
}

class PinClusterIndex {
  PinClusterIndex._({
    required this.pins,
    required this.minZoom,
    required this.maxZoom,
    required this.maxClusterRadius,
    required this.crs,
    required this._levels,
    required this._pinIndexById,
    required List<String> distinctGroupIds,
  }) : distinctGroupIds = List.unmodifiable(distinctGroupIds);

  factory PinClusterIndex.build(
    Iterable<PinEntity> sourcePins, {
    int minZoom = 2,
    int maxZoom = 18,
    double maxClusterRadius = 44.0,
    Crs crs = const Epsg3857(),
  }) {
    final pins = <PinEntity>[];
    final pinIndexById = <String, int>{};
    final groupIdSet = <String>{};
    for (final pin in sourcePins) {
      if (!pin.latitude.isFinite || !pin.longitude.isFinite) continue;
      pinIndexById[pin.pinId] = pins.length;
      pins.add(pin);
      if (pin.groupId.isNotEmpty) {
        groupIdSet.add(pin.groupId);
      }
    }

    final levelCount = maxZoom - minZoom + 1;
    if (pins.isEmpty) {
      final emptyLevel = _ZoomLevelData(
        entries: const [],
        flatPinIndices: Int32List(0),
        entryIndexByPin: Int32List(0),
      );
      return PinClusterIndex._(
        pins: const [],
        minZoom: minZoom,
        maxZoom: maxZoom,
        maxClusterRadius: maxClusterRadius,
        crs: crs,
        levels: List<_ZoomLevelData>.filled(levelCount, emptyLevel),
        pinIndexById: const {},
        distinctGroupIds: const [],
      );
    }

    final pinCount = pins.length;
    final projection = crs.projection;
    final pinNx = Float64List(pinCount);
    final pinNy = Float64List(pinCount);
    for (var i = 0; i < pinCount; i++) {
      final pin = pins[i];
      final projected = projection.project(LatLng(pin.latitude, pin.longitude));
      final (nx, ny) = crs.transform(projected.dx, projected.dy, 1.0);
      pinNx[i] = nx;
      pinNy[i] = ny;
    }

    final levels = List<_ZoomLevelData?>.filled(levelCount, null);
    final radiusSq = maxClusterRadius * maxClusterRadius;

    var prevClusters = List<_WorkingCluster>.generate(
      pinCount,
      (i) => _WorkingCluster(
        seedX: 0,
        seedY: 0,
        sumNx: pinNx[i],
        sumNy: pinNy[i],
        count: 1,
        pinIndices: <int>[i],
      ),
      growable: false,
    );

    const int cellRowStride = 67108864;

    for (var zoom = maxZoom; zoom >= minZoom; zoom--) {
      final worldSize = crs.scale(zoom.toDouble());
      final grid = HashMap<int, List<_WorkingCluster>>();
      final nextClusters = <_WorkingCluster>[];

      for (var i = 0; i < prevClusters.length; i++) {
        final item = prevClusters[i];
        final itemNx = item.sumNx / item.count;
        final itemNy = item.sumNy / item.count;
        final px = itemNx * worldSize;
        final py = itemNy * worldSize;
        final cx = (px / maxClusterRadius).floor();
        final cy = (py / maxClusterRadius).floor();

        _WorkingCluster? closest;
        var closestDistSq = radiusSq;

        for (var dy = -1; dy <= 1; dy++) {
          final rowBase = (cy + dy) * cellRowStride;
          for (var dx = -1; dx <= 1; dx++) {
            final bucket = grid[rowBase + (cx + dx)];
            if (bucket == null) continue;
            for (var b = 0; b < bucket.length; b++) {
              final candidate = bucket[b];
              final ddx = px - candidate.seedX;
              final ddy = py - candidate.seedY;
              final distSq = ddx * ddx + ddy * ddy;
              if (distSq <= closestDistSq) {
                closestDistSq = distSq;
                closest = candidate;
              }
            }
          }
        }

        if (closest != null) {
          closest.sumNx += item.sumNx;
          closest.sumNy += item.sumNy;
          closest.count += item.count;
          closest.pinIndices.addAll(item.pinIndices);
        } else {
          final created = _WorkingCluster(
            seedX: px,
            seedY: py,
            sumNx: item.sumNx,
            sumNy: item.sumNy,
            count: item.count,
            pinIndices: List<int>.of(item.pinIndices),
          );
          nextClusters.add(created);
          (grid[cy * cellRowStride + cx] ??= <_WorkingCluster>[]).add(created);
        }
      }

      nextClusters.sort(
        (a, b) => (a.sumNx / a.count).compareTo(b.sumNx / b.count),
      );

      final flatPinIndices = Int32List(pinCount);
      final entryIndexByPin = Int32List(pinCount);
      final entries = List<PinClusterEntry>.filled(
        nextClusters.length,
        const PinClusterEntry(
          index: 0,
          nx: 0,
          ny: 0,
          count: 0,
          singlePinIndex: -1,
          pinStart: 0,
          pinLength: 0,
        ),
      );

      var flatCursor = 0;
      for (var eIdx = 0; eIdx < nextClusters.length; eIdx++) {
        final cluster = nextClusters[eIdx];
        final start = flatCursor;
        final ids = cluster.pinIndices;
        for (var k = 0; k < ids.length; k++) {
          final pIdx = ids[k];
          flatPinIndices[flatCursor++] = pIdx;
          entryIndexByPin[pIdx] = eIdx;
        }
        entries[eIdx] = PinClusterEntry(
          index: eIdx,
          nx: cluster.sumNx / cluster.count,
          ny: cluster.sumNy / cluster.count,
          count: cluster.count,
          singlePinIndex: cluster.count == 1 ? ids[0] : -1,
          pinStart: start,
          pinLength: cluster.count,
        );
      }

      levels[zoom - minZoom] = _ZoomLevelData(
        entries: entries,
        flatPinIndices: flatPinIndices,
        entryIndexByPin: entryIndexByPin,
      );
      prevClusters = nextClusters;
    }

    return PinClusterIndex._(
      pins: List.unmodifiable(pins),
      minZoom: minZoom,
      maxZoom: maxZoom,
      maxClusterRadius: maxClusterRadius,
      crs: crs,
      levels: levels.cast<_ZoomLevelData>(),
      pinIndexById: pinIndexById,
      distinctGroupIds: groupIdSet.toList(growable: false),
    );
  }

  final List<PinEntity> pins;
  final int minZoom;
  final int maxZoom;
  final double maxClusterRadius;
  final Crs crs;
  final List<_ZoomLevelData> _levels;
  final Map<String, int> _pinIndexById;
  final List<String> distinctGroupIds;

  bool get isEmpty => pins.isEmpty;

  PinClusterIndex? reuseGeometryIfUnchanged(Iterable<PinEntity> sourcePins) {
    final incomingById = <String, PinEntity>{};
    for (final pin in sourcePins) {
      if (!pin.latitude.isFinite || !pin.longitude.isFinite) continue;
      incomingById[pin.pinId] = pin;
    }
    if (incomingById.length != pins.length) return null;

    var identicalMetadata = true;
    final updatedPins = List<PinEntity>.filled(
      pins.length,
      pins.isEmpty
          ? PinEntity(
              pinId: '',
              latitude: 0,
              longitude: 0,
              creationDate: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              creator: '',
              groupId: '',
              ttl: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              onlySession: true,
            )
          : pins.first,
    );
    final groupIdSet = <String>{};
    for (var i = 0; i < pins.length; i++) {
      final prev = pins[i];
      final next = incomingById[prev.pinId];
      if (next == null ||
          next.latitude != prev.latitude ||
          next.longitude != prev.longitude) {
        return null;
      }
      updatedPins[i] = next;
      if (next.groupId.isNotEmpty) {
        groupIdSet.add(next.groupId);
      }
      if (identicalMetadata &&
          (next.groupId != prev.groupId ||
              next.isGone != prev.isGone ||
              next.title != prev.title ||
              next.description != prev.description ||
              next.imageBlurhash != prev.imageBlurhash)) {
        identicalMetadata = false;
      }
    }
    if (identicalMetadata) return this;
    return PinClusterIndex._(
      pins: List.unmodifiable(updatedPins),
      minZoom: minZoom,
      maxZoom: maxZoom,
      maxClusterRadius: maxClusterRadius,
      crs: crs,
      levels: _levels,
      pinIndexById: _pinIndexById,
      distinctGroupIds: groupIdSet.toList(growable: false),
    );
  }

  PinEntity? pinById(String pinId) {
    final idx = _pinIndexById[pinId];
    return idx == null ? null : pins[idx];
  }

  int indexOfPinId(String? pinId) =>
      pinId == null ? -1 : (_pinIndexById[pinId] ?? -1);

  int _levelIndex(int zoom) => (zoom - minZoom).clamp(0, _levels.length - 1);

  int entryIndexForPin(int zoom, int pinIndex) {
    if (pinIndex < 0 || pinIndex >= pins.length) return -1;
    return _levels[_levelIndex(zoom)].entryIndexByPin[pinIndex];
  }

  List<PinEntity> pinsInEntry(
    int zoom,
    PinClusterEntry entry, {
    int excludedPinIndex = -1,
  }) {
    final flat = _levels[_levelIndex(zoom)].flatPinIndices;
    final result = <PinEntity>[];
    final end = entry.pinStart + entry.pinLength;
    for (var i = entry.pinStart; i < end; i++) {
      final pIdx = flat[i];
      if (pIdx != excludedPinIndex) {
        result.add(pins[pIdx]);
      }
    }
    return result;
  }

  PinEntity? remainingPinInPair(
    int zoom,
    PinClusterEntry entry,
    int excludedPinIndex,
  ) {
    final flat = _levels[_levelIndex(zoom)].flatPinIndices;
    final end = entry.pinStart + entry.pinLength;
    for (var i = entry.pinStart; i < end; i++) {
      final pIdx = flat[i];
      if (pIdx != excludedPinIndex) return pins[pIdx];
    }
    return null;
  }

  LatLng latLngForNormalized(double nx, double ny) =>
      crs.offsetToLatLng(Offset(nx * 256.0, ny * 256.0), 0.0);

  void visitVisible({
    required int zoom,
    required double minNx,
    required double maxNx,
    required double minNy,
    required double maxNy,
    required void Function(PinClusterEntry entry) visit,
  }) {
    if (pins.isEmpty) return;
    final entries = _levels[_levelIndex(zoom)].entries;
    if (entries.isEmpty) return;

    var lo = 0;
    var hi = entries.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].nx < minNx) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }

    for (var i = lo; i < entries.length; i++) {
      final entry = entries[i];
      if (entry.nx > maxNx) break;
      if (entry.ny >= minNy && entry.ny <= maxNy) {
        visit(entry);
      }
    }
  }
}
