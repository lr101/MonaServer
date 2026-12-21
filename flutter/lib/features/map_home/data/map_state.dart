import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/map_home/data/pin_cluster_index.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker.dart';
import 'package:flutter/animation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'map_state.freezed.dart';
part 'map_state.g.dart';

abstract interface class LocationPermissionGateway {
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();
}

class GeolocatorLocationPermissionGateway implements LocationPermissionGateway {
  @override
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  @override
  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();
}

Future<bool> hasLocationPermission(
  LocationPermissionGateway permissions,
) async {
  var permission = await permissions.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await permissions.requestPermission();
  }
  return permission != LocationPermission.denied &&
      permission != LocationPermission.deniedForever;
}

class MapLocationAnimator {
  MapLocationAnimator({
    required this.controller,
    required this.move,
    required this.onComplete,
  }) : _curvedAnimation = CurvedAnimation(
         parent: controller,
         curve: Curves.easeOutCubic,
       );

  final AnimationController controller;
  final void Function(LatLng center, double zoom) move;
  final void Function(LatLng center, double zoom) onComplete;
  final CurvedAnimation _curvedAnimation;
  VoidCallback? _animationListener;
  AnimationStatusListener? _statusListener;

  void animate({
    required LatLng currentCenter,
    required double currentZoom,
    required LatLng destination,
    required double destinationZoom,
    Duration? duration,
  }) {
    controller.stop();
    _removeListeners();

    if (duration == Duration.zero) {
      move(destination, destinationZoom);
      onComplete(destination, destinationZoom);
      return;
    }

    if (duration != null) {
      controller.duration = duration;
    }

    final latitude = Tween<double>(
      begin: currentCenter.latitude,
      end: destination.latitude,
    );
    final longitude = Tween<double>(
      begin: currentCenter.longitude,
      end: destination.longitude,
    );
    final zoom = Tween<double>(begin: currentZoom, end: destinationZoom);

    _animationListener = () {
      move(
        LatLng(
          latitude.evaluate(_curvedAnimation),
          longitude.evaluate(_curvedAnimation),
        ),
        zoom.evaluate(_curvedAnimation),
      );
    };
    _statusListener = (status) {
      if (status != AnimationStatus.completed) {
        return;
      }
      _removeListeners();
      onComplete(destination, destinationZoom);
    };
    controller.addListener(_animationListener!);
    controller.addStatusListener(_statusListener!);
    controller.forward(from: 0);
  }

  void dispose() {
    controller.stop();
    _removeListeners();
    _curvedAnimation.dispose();
  }

  void _removeListeners() {
    final animationListener = _animationListener;
    if (animationListener != null) {
      controller.removeListener(animationListener);
      _animationListener = null;
    }
    final statusListener = _statusListener;
    if (statusListener != null) {
      controller.removeStatusListener(statusListener);
      _statusListener = null;
    }
  }
}

@freezed
abstract class MapState with _$MapState {
  const factory MapState({required List<Marker> markers}) = _MapState;
}

/// Cached O(N) spatial cluster index for all currently active map pins.
///
/// Kept alive across tab evictions so returning to the map never re-clusters
/// unchanged pins, and pin selection skips the selected pin in O(1) without
/// rebuilding the index.
final pinClusterIndexProvider = Provider<PinClusterIndex>((ref) {
  final pins = ref.watch(activatedPinsWithoutLoadingProvider);
  return PinClusterIndex.build(pins);
});

@Riverpod(keepAlive: true)
class MapStates extends _$MapStates {
  @override
  MapState build() {
    return MapState(
      markers: ref.watch(activatedPinsWithoutLoadingProvider).map((pin) {
        return CustomMarkerWidget(pinDto: pin);
      }).toList(),
    );
  }
}

@Riverpod(keepAlive: true)
Stream<Position> currentLocation(Ref ref) async* {
  final session = ref.watch(accountSessionProvider);
  if (!session.isActive) return;
  final sharedPrefs = ref.watch(sharedPreferencesProvider);
  if (!await hasLocationPermission(GeolocatorLocationPermissionGateway())) {
    return;
  }

  if (!session.isActive) return;
  final positionStream = Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 25,
    ),
  );
  var first = true;
  await for (final position in positionStream) {
    if (!session.isActive) return;
    if (first) {
      first = false;
      sharedPrefs.setDouble('lastKnownLong', position.longitude);
      sharedPrefs.setDouble('lastKnownLat', position.latitude);
    }
    yield position;
  }
}

@Riverpod(keepAlive: true)
class MapZoomLevel extends _$MapZoomLevel {
  @override
  double build() {
    return 5;
  }

  void setZoom(double zoom) {
    state = zoom;
  }
}
