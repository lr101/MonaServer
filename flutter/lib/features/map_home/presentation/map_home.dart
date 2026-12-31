import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/geo_json_repository.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/geojson_service.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/map_home/data/pin_cluster_index.dart';
import 'package:buff_lisa/features/map_home/presentation/fast_map_cluster_layer.dart';
import 'package:buff_lisa/features/map_home/presentation/join_group_hint.dart';
import 'package:buff_lisa/features/map_home/presentation/osm_copyright.dart';
import 'package:buff_lisa/features/map_home/presentation/pin_cluster_preview_marker.dart';
import 'package:buff_lisa/features/map_home/presentation/ranking_panel.dart';
import 'package:buff_lisa/features/map_home/presentation/selected_pin_card.dart';
import 'package:buff_lisa/features/navigation/presentation/floating_navigation_dock.dart';
import 'package:buff_lisa/widgets/custom_interaction/presentation/custom_error_snack_bar.dart';
import 'package:buff_lisa/widgets/custom_map_setup/presentation/custom_tile_layer.dart';
import 'package:buff_lisa/widgets/group_selector/presentation/map_top_bar.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/remote_pin_image.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_location_marker/flutter_map_location_marker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

class _ClusterPreviewSelection {
  const _ClusterPreviewSelection({
    required this.clusterKey,
    required this.center,
    required this.pins,
    required this.markerSignature,
  });

  final String clusterKey;
  final LatLng center;
  final List<PinEntity> pins;
  final int markerSignature;
}

class MapHome extends ConsumerStatefulWidget {
  const MapHome({super.key});

  @override
  ConsumerState<MapHome> createState() => _MapHomeState();
}

class _MapHomeState extends ConsumerState<MapHome>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  final MapController _controller = MapController();
  final ValueNotifier<double> _rankingExtent = ValueNotifier(0);
  late final AnimationController _animateController;
  late final MapLocationAnimator _locationAnimator;
  String? _openClusterKey;
  String? _previewClusterKey;
  List<PinEntity> _previewPins = const [];
  LatLng? _previewCenter;
  int? _previewMarkerSignature;
  _ClusterPreviewSelection? _pendingClusterPreview;
  bool _previewInvalidationScheduled = false;
  PinEntity? _selectedPin;
  PinClusterIndex? _lastSignatureIndex;
  int _cachedPinSignature = 0;
  Timer? _zoomSyncTimer;
  int _lastPublishedGeoBucket = -2;
  double _latestZoom = 5;

  static const double maxMapZoom = 18;

  static final LocationMarkerStyle _locationMarkerStyle = LocationMarkerStyle(
    markerSize: const Size.square(34),
    accuracyCircleColor: const Color(0x221A73E8),
    marker: Center(
      child: Container(
        width: 34,
        height: 34,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0x291A73E8),
        ),
        child: Center(
          child: Container(
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1A73E8),
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 5,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  static int _zoomGeoBucket(double zoom) {
    if (zoom >= 11) return 2;
    if (zoom >= 6) return 1;
    if (zoom >= 3) return 0;
    return -1;
  }

  void _syncZoomProvider(double zoom, {bool immediate = false}) {
    _latestZoom = zoom;
    final bucket = _zoomGeoBucket(zoom);
    if (immediate || bucket != _lastPublishedGeoBucket) {
      _zoomSyncTimer?.cancel();
      _zoomSyncTimer = null;
      _lastPublishedGeoBucket = bucket;
      ref.read(mapZoomLevelProvider.notifier).setZoom(zoom);
      return;
    }
    _zoomSyncTimer ??= Timer(const Duration(milliseconds: 220), () {
      _zoomSyncTimer = null;
      if (!mounted) return;
      _lastPublishedGeoBucket = _zoomGeoBucket(_latestZoom);
      ref.read(mapZoomLevelProvider.notifier).setZoom(_latestZoom);
    });
  }

  static const Duration _cameraFlyDuration = Duration(milliseconds: 320);
  static const Duration _zoomButtonDuration = Duration(milliseconds: 200);

  @override
  void initState() {
    super.initState();
    _animateController = AnimationController(
      duration: _cameraFlyDuration,
      vsync: this,
    );
    _locationAnimator = MapLocationAnimator(
      controller: _animateController,
      move: _controller.move,
      onComplete: (center, zoom) {
        _syncZoomProvider(zoom, immediate: true);
        ref
            .read(districtServiceProvider.notifier)
            .updateLatLong(center.latitude, center.longitude, zoom);
        ref.read(districtServiceProvider.notifier).refetch();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pending = ref.read(mapFocusPinProvider);
      if (pending != null) {
        _focusPin(pending);
      } else {
        moveToCurrentPosition(showPermissionError: false);
      }
    });
  }

  int _cameraRequest = 0;

  void _focusPin(PinEntity pin) {
    _cameraRequest++;
    setState(() {
      _selectedPin = pin;
      _openClusterKey = null;
      _pendingClusterPreview = null;
    });
    setLocation(LatLng(pin.latitude, pin.longitude), 16);
    ref.read(mapFocusPinProvider.notifier).clear();
  }

  @override
  void dispose() {
    _zoomSyncTimer?.cancel();
    _locationAnimator.dispose();
    _animateController.dispose();
    _controller.dispose();
    _rankingExtent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen<PinEntity?>(mapFocusPinProvider, (_, next) {
      if (next != null) _focusPin(next);
    });
    final panelHeaderSize = rankingHeaderHeight(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hasDock =
        MediaQuery.sizeOf(context).width < 600 &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    final trayBottom = hasDock
        ? bottomInset - (navigationDockHeight + navigationDockMargin)
        : bottomInset;
    final navigationClearance = hasDock ? navigationDockHeight + 8.0 : 0.0;
    final clusterIndex = ref.watch(pinClusterIndexProvider);
    final initialZoom = ref.read(mapZoomLevelProvider);
    if (_lastPublishedGeoBucket == -2) {
      _latestZoom = initialZoom;
      _lastPublishedGeoBucket = _zoomGeoBucket(initialZoom);
    }
    final markerSignature = _previewPins.isEmpty
        ? 0
        : _pinSignature(clusterIndex);
    if (_previewPins.isNotEmpty) {
      _closePreviewWhenMarkerDataChanges(markerSignature);
    }
    final previewIsOpen =
        _openClusterKey != null &&
        _openClusterKey == _previewClusterKey &&
        _previewMarkerSignature == markerSignature;
    final previewSize = PinClusterPreviewMarker.sizeForCount(
      _previewPins.length,
    );
    final selectedPin = _reconcileSelectedPin(clusterIndex);
    return Stack(
      children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _controller,
            options: MapOptions(
              backgroundColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF1E242C)
                  : const Color(0xFFECEEEB),
              minZoom: 2,
              maxZoom: maxMapZoom,
              initialZoom: initialZoom,
              keepAlive: true,
              initialCenter: ref.read(lastKnownLocationProvider),
              onTap: (tapPosition, _) {
                final relative = tapPosition.relative;
                if (relative != null) {
                  final hit = FastMapClusterLayer.hitTest(
                    clusterIndex: clusterIndex,
                    selectedPinId: selectedPin?.pinId,
                    camera: _controller.camera,
                    localPosition: relative,
                  );
                  switch (hit) {
                    case MapClusterBubbleHit(:final pins, :final center):
                      _onClusterPressed(pins, center);
                      return;
                    case MapPinHit(:final pin):
                      _onPinSelected(pin);
                      return;
                    case null:
                      break;
                  }
                }
                if (_selectedPin != null) {
                  setState(() => _selectedPin = null);
                }
              },
              onPointerUp: (event, point) {
                ref.read(districtServiceProvider.notifier).refetch();
              },
              onMapEvent: (event) {
                if (event is MapEventDoubleTapZoomEnd ||
                    event is MapEventScrollWheelZoom) {
                  ref.read(districtServiceProvider.notifier).refetch();
                }
              },
              onPositionChanged: (position, hasGesture) {
                if (position.zoom < maxMapZoom &&
                    (_openClusterKey != null ||
                        _pendingClusterPreview != null)) {
                  setState(() {
                    _openClusterKey = null;
                    _pendingClusterPreview = null;
                  });
                }
                if (position.zoom != _latestZoom) {
                  _syncZoomProvider(position.zoom);
                }
                ref
                    .read(districtServiceProvider.notifier)
                    .updateLatLong(
                      position.center.latitude,
                      position.center.longitude,
                      position.zoom,
                    );
              },
              interactionOptions: const InteractionOptions(
                flags:
                    InteractiveFlag.pinchZoom |
                    InteractiveFlag.doubleTapZoom |
                    InteractiveFlag.scrollWheelZoom |
                    InteractiveFlag.drag,
              ),
            ),
            children: [
              const CustomTileLayer(),
              CurrentLocationLayer(
                style: _locationMarkerStyle,
                headingStream: const Stream.empty(),
              ),
              FastMapClusterLayer(
                clusterIndex: clusterIndex,
                selectedPinId: selectedPin?.pinId,
                onPinTap: _onPinSelected,
                onClusterTap: _onClusterPressed,
              ),
              if (selectedPin != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      key: ValueKey('selected-pin-marker-${selectedPin.pinId}'),
                      point: LatLng(
                        selectedPin.latitude,
                        selectedPin.longitude,
                      ),
                      width: 76,
                      height: 86,
                      alignment: Alignment.topCenter,
                      child: Semantics(
                        button: true,
                        label: 'View details',
                        child: GestureDetector(
                          onTap: () => context.pushNamed(
                            'viewImage',
                            pathParameters: {'id': selectedPin.pinId},
                          ),
                          child: Builder(
                            builder: (context) {
                              final theme = Theme.of(context);
                              final colors = theme.colorScheme;
                              final isLight =
                                  theme.brightness == Brightness.light;
                              final accent = colors.primaryContainer;
                              return SizedBox(
                                width: 76,
                                height: 86,
                                child: Stack(
                                  alignment: Alignment.topCenter,
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned(
                                      bottom: 0,
                                      child: Container(
                                        width: 14,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: isLight ? 0.28 : 0.55,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      bottom: 3,
                                      child: CustomPaint(
                                        size: const Size(20, 14),
                                        painter: _SelectedPinTipPainter(
                                          fillColor: accent,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 4,
                                      child: Container(
                                        width: 68,
                                        height: 68,
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: accent,
                                          boxShadow: [
                                            BoxShadow(
                                              color: accent.withValues(
                                                alpha: isLight ? 0.42 : 0.50,
                                              ),
                                              blurRadius: 14,
                                              spreadRadius: 2,
                                            ),
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: isLight ? 0.22 : 0.48,
                                              ),
                                              blurRadius: 8,
                                              offset: const Offset(0, 3),
                                            ),
                                          ],
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isLight
                                                ? Colors.white
                                                : colors.surfaceContainerLowest,
                                          ),
                                          child: ClipOval(
                                            child: RemotePinImage(
                                              pinId: selectedPin.pinId,
                                              photoId: selectedPin.photoId,
                                              thumbnailUrl:
                                                  selectedPin.photoThumbnailUrl,
                                              imageUrl: selectedPin.photoUrl,
                                              blurhash:
                                                  selectedPin.imageBlurhash,
                                              alignment: Alignment.center,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              if (_previewPins.isNotEmpty && _previewCenter != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      key: const ValueKey('pin-cluster-preview'),
                      point: _previewCenter!,
                      width: previewSize.width,
                      height: previewSize.height,
                      child: PinClusterPreviewMarker(
                        pins: _previewPins,
                        isOpen: previewIsOpen,
                        onPinSelected: (pinId) => context.pushNamed(
                          'viewImage',
                          pathParameters: {'id': pinId},
                        ),
                        onClosed: _onClusterPreviewClosed,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Positioned.fill(
          child: RepaintBoundary(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return ValueListenableBuilder<double>(
                  valueListenable: _rankingExtent,
                  builder: (context, extent, _) {
                    final availableHeight = constraints.maxHeight - trayBottom;
                    final trayHeight = extent == 0
                        ? panelHeaderSize + navigationClearance
                        : availableHeight * extent;
                    final controlBottom = selectedPin != null
                        ? bottomInset + 170
                        : trayBottom + trayHeight;
                    final isWideMap = !hasDock && constraints.maxWidth >= 600;
                    return Stack(
                      children: [
                        Positioned(
                          bottom: isWideMap ? 16 : controlBottom + 12,
                          right: 16,
                          child: Builder(
                            builder: (context) {
                              final colors = Theme.of(context).colorScheme;
                              final isLight =
                                  colors.brightness == Brightness.light;
                              final controlBg = isLight
                                  ? colors.surfaceContainerLowest
                                  : colors.surfaceContainerHigh;
                              final recenterButton = FloatingActionButton(
                                heroTag: 'moveToCurrentLocation',
                                tooltip: 'My location',
                                shape: const CircleBorder(),
                                backgroundColor: controlBg,
                                foregroundColor: colors.onSurface,
                                elevation: 4,
                                onPressed: () => moveToCurrentPosition(
                                  showPermissionError: true,
                                ),
                                child: const Icon(Icons.my_location_rounded),
                              );
                              if (!isWideMap) return recenterButton;
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Material(
                                    color: controlBg,
                                    elevation: 4,
                                    shadowColor: Colors.black.withValues(
                                      alpha: isLight ? 0.18 : 0.45,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                      side: BorderSide(
                                        color: colors.outlineVariant.withValues(
                                          alpha: isLight ? 0.65 : 0.72,
                                        ),
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Zoom in',
                                          onPressed: () => _animateZoomBy(1),
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 44,
                                                height: 44,
                                              ),
                                          color: colors.onSurface,
                                          icon: const Icon(
                                            Icons.add_rounded,
                                            size: 20,
                                          ),
                                        ),
                                        Container(
                                          width: 26,
                                          height: 1,
                                          color: colors.outlineVariant
                                              .withValues(alpha: 0.55),
                                        ),
                                        IconButton(
                                          tooltip: 'Zoom out',
                                          onPressed: () => _animateZoomBy(-1),
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 44,
                                                height: 44,
                                              ),
                                          color: colors.onSurface,
                                          icon: const Icon(
                                            Icons.remove_rounded,
                                            size: 20,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  recenterButton,
                                ],
                              );
                            },
                          ),
                        ),
                        Positioned(
                          bottom: isWideMap ? 16 : controlBottom + 6,
                          left: isWideMap
                              ? (selectedPin != null ? 456 : 388)
                              : 16,
                          child: const OsmCopyright(),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
        SafeArea(
          child: RepaintBoundary(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, hasDock ? 8 : 16, 16, 0),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MapTopBar(),
                  SizedBox(height: 8),
                  JoinGroupHintOverlay(),
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(
          bottom: trayBottom,
          child: Offstage(
            offstage: selectedPin != null,
            child: RepaintBoundary(
              child: NotificationListener<DraggableScrollableNotification>(
                onNotification: (notification) {
                  if (hasDock) {
                    _rankingExtent.value = notification.extent;
                  }
                  return false;
                },
                child: RankingSlidingPanel(
                  headerPixelHeight: panelHeaderSize,
                  navigationClearance: navigationClearance,
                  onRefreshRegion: () async {
                    await clearCachedRankings(ref);
                    await ref
                        .read(districtServiceProvider.notifier)
                        .refetch(force: true);
                  },
                ),
              ),
            ),
          ),
        ),
        if (selectedPin != null)
          Positioned(
            left: 16,
            right: hasDock ? 16 : null,
            bottom: hasDock ? bottomInset - 2 : 16 + bottomInset,
            child: _SelectedPinCardTransition(
              pinId: selectedPin.pinId,
              child: RepaintBoundary(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: hasDock ? 420 : 428),
                  child: SelectedPinCard(
                    pin: selectedPin,
                    onOpenDetails: () => context.pushNamed(
                      'viewImage',
                      pathParameters: {'id': selectedPin.pinId},
                    ),
                    onClose: () => setState(() => _selectedPin = null),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  PinEntity? _reconcileSelectedPin(PinClusterIndex clusterIndex) {
    final current = _selectedPin;
    if (current == null) return null;
    final live = clusterIndex.pinById(current.pinId);
    if (live == null) return current;
    if (identical(current, live) ||
        (current.photoId == null &&
            current.photoUrl == null &&
            current.photoThumbnailUrl == null)) {
      return live;
    }
    return PinEntity(
      pinId: live.pinId,
      latitude: live.latitude,
      longitude: live.longitude,
      creationDate: current.creationDate,
      title: live.title,
      description: current.description ?? live.description,
      imageBlurhash: current.imageBlurhash ?? live.imageBlurhash,
      creator: current.creator.isNotEmpty ? current.creator : live.creator,
      groupId: live.groupId,
      isHidden: live.isHidden,
      isGone: live.isGone,
      lastSynced: live.lastSynced,
      photoId: current.photoId,
      photoUrl: current.photoUrl,
      photoThumbnailUrl: current.photoThumbnailUrl,
      contributorUsername:
          current.contributorUsername ?? live.contributorUsername,
      keepAlive: live.keepAlive,
      hits: live.hits,
      ttl: live.ttl,
      onlySession: live.onlySession,
    );
  }

  void _onPinSelected(PinEntity pin) {
    setState(() {
      _selectedPin = pin;
      _openClusterKey = null;
      _pendingClusterPreview = null;
    });
  }

  String _clusterKeyForPins(List<PinEntity> pins) {
    final pinIds = pins.map((pin) => pin.pinId).toList()..sort();
    return pinIds.join('|');
  }

  void _onClusterPressed(List<PinEntity> pins, LatLng clusterCenter) {
    final currentZoom = _controller.camera.zoom;
    if (currentZoom >= maxMapZoom) {
      if (pins.isEmpty) return;
      final clusterKey = _clusterKeyForPins(pins);
      final markerSignature = _pinSignature(ref.read(pinClusterIndexProvider));
      final selection = _ClusterPreviewSelection(
        clusterKey: clusterKey,
        center: clusterCenter,
        pins: pins,
        markerSignature: markerSignature,
      );
      final isCurrentPreviewOpen =
          _openClusterKey == clusterKey &&
          _previewClusterKey == clusterKey &&
          _previewMarkerSignature == markerSignature;
      if (isCurrentPreviewOpen) {
        setState(() {
          _openClusterKey = null;
          _pendingClusterPreview = null;
        });
      } else if (_previewPins.isNotEmpty) {
        setState(() {
          _openClusterKey = null;
          _pendingClusterPreview = selection;
        });
      } else {
        setState(() => _applyClusterPreview(selection));
      }
      return;
    }

    final nextZoom = (currentZoom.ceil() + 1)
        .clamp(2, maxMapZoom.toInt())
        .toDouble();
    if (nextZoom <= currentZoom) return;

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _locationAnimator.animate(
      currentCenter: _controller.camera.center,
      currentZoom: _controller.camera.zoom,
      destination: clusterCenter,
      destinationZoom: nextZoom,
      duration: reduceMotion ? Duration.zero : _cameraFlyDuration,
    );
  }

  void _onClusterPreviewClosed() {
    if (!mounted || _previewPins.isEmpty) return;
    final pendingPreview = _pendingClusterPreview;
    final currentMarkerSignature = _pinSignature(
      ref.read(pinClusterIndexProvider),
    );
    if (pendingPreview != null &&
        pendingPreview.markerSignature == currentMarkerSignature) {
      setState(() => _applyClusterPreview(pendingPreview));
      return;
    }

    final currentPreviewIsOpen =
        _openClusterKey != null &&
        _openClusterKey == _previewClusterKey &&
        _previewMarkerSignature == currentMarkerSignature;
    if (currentPreviewIsOpen) return;

    setState(() {
      _openClusterKey = null;
      _previewClusterKey = null;
      _previewPins = const [];
      _previewCenter = null;
      _previewMarkerSignature = null;
      _pendingClusterPreview = null;
      _previewInvalidationScheduled = false;
    });
  }

  void _applyClusterPreview(_ClusterPreviewSelection selection) {
    _openClusterKey = selection.clusterKey;
    _previewClusterKey = selection.clusterKey;
    _previewPins = List.unmodifiable(selection.pins);
    _previewCenter = selection.center;
    _previewMarkerSignature = selection.markerSignature;
    _pendingClusterPreview = null;
  }

  void _closePreviewWhenMarkerDataChanges(int markerSignature) {
    if (_previewPins.isEmpty || _previewInvalidationScheduled) return;
    final expectedSignature =
        _pendingClusterPreview?.markerSignature ?? _previewMarkerSignature;
    if (expectedSignature == markerSignature) return;

    _previewInvalidationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final latestMarkerSignature = _pinSignature(
        ref.read(pinClusterIndexProvider),
      );
      final latestExpectedSignature =
          _pendingClusterPreview?.markerSignature ?? _previewMarkerSignature;
      if (latestExpectedSignature != latestMarkerSignature) {
        setState(() {
          _openClusterKey = null;
          _pendingClusterPreview = null;
        });
      }
      _previewInvalidationScheduled = false;
    });
  }

  int _pinSignature(PinClusterIndex index) {
    if (identical(index, _lastSignatureIndex)) {
      return _cachedPinSignature;
    }
    _lastSignatureIndex = index;
    return _cachedPinSignature = Object.hashAllUnordered(
      index.pins.map(
        (pin) => Object.hash(pin.pinId, pin.latitude, pin.longitude),
      ),
    );
  }

  Future<void> moveToCurrentPosition({
    required bool showPermissionError,
  }) async {
    if (!await hasLocationPermission(GeolocatorLocationPermissionGateway())) {
      if (showPermissionError) {
        CustomErrorSnackBar.message(
          message: 'Some functions do not work without location permission',
          type: CustomErrorSnackBarType.error,
        );
      }
      return;
    }
    final request = ++_cameraRequest;
    try {
      final session = ref.read(accountSessionProvider);
      final destLocation = await Geolocator.getCurrentPosition();
      if (!mounted || request != _cameraRequest) {
        return;
      }
      if (session.isActive) {
        try {
          final prefs = ref.read(sharedPreferencesProvider);
          unawaited(
            prefs.setDouble(
              GlobalDataRepository.lastKnownLat,
              destLocation.latitude,
            ),
          );
          unawaited(
            prefs.setDouble(
              GlobalDataRepository.lastKnownLong,
              destLocation.longitude,
            ),
          );
        } catch (error, stack) {
          reportFailure(FailureSite.preferences, error, stack);
        }
      }
      setLocation(LatLng(destLocation.latitude, destLocation.longitude), 15);
    } catch (_) {
      CustomErrorSnackBar.message(
        message: 'Could not determine your current location',
        type: CustomErrorSnackBarType.error,
      );
    }
  }

  void _animateZoomBy(double delta) {
    final camera = _controller.camera;
    final nextZoom = (camera.zoom + delta).clamp(2.0, maxMapZoom);
    if (nextZoom == camera.zoom) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _locationAnimator.animate(
      currentCenter: camera.center,
      currentZoom: camera.zoom,
      destination: camera.center,
      destinationZoom: nextZoom,
      duration: reduceMotion ? Duration.zero : _zoomButtonDuration,
    );
  }

  void setLocation(LatLng location, double zoom) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _locationAnimator.animate(
      currentCenter: _controller.camera.center,
      currentZoom: _controller.camera.zoom,
      destination: location,
      destinationZoom: zoom,
      duration: reduceMotion ? Duration.zero : _cameraFlyDuration,
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class _SelectedPinCardTransition extends StatefulWidget {
  const _SelectedPinCardTransition({required this.pinId, required this.child});

  final String pinId;
  final Widget child;

  @override
  State<_SelectedPinCardTransition> createState() =>
      _SelectedPinCardTransitionState();
}

class _SelectedPinCardTransitionState extends State<_SelectedPinCardTransition>
    with SingleTickerProviderStateMixin {
  static final Animatable<double> _fadeTween = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  static final Animatable<Offset> _slideTween = Tween<Offset>(
    begin: const Offset(0.0, 0.08),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    )..forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant _SelectedPinCardTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pinId != widget.pinId) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return FadeTransition(
      opacity: _controller.drive(_fadeTween),
      child: SlideTransition(
        position: _controller.drive(_slideTween),
        child: widget.child,
      ),
    );
  }
}

class _SelectedPinTipPainter extends CustomPainter {
  const _SelectedPinTipPainter({required this.fillColor});

  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(
        size.width * 0.25,
        size.height * 0.5,
        size.width / 2,
        size.height,
      )
      ..quadraticBezierTo(size.width * 0.75, size.height * 0.5, size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = fillColor);
  }

  @override
  bool shouldRepaint(covariant _SelectedPinTipPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor;
}
