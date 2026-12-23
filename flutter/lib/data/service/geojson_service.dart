import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'geojson_service.g.dart';

@Riverpod(keepAlive: true)
class DistrictService extends _$DistrictService {
  double _lat = 0;
  double _long = 0;
  double _zoom = 0;
  double? _latitudeNew;
  double? _longitudeNew;
  late RankingApi rankingApi;
  final Logger _logger = Logger();

  bool _isFetching = false;
  bool _hasPendingRequest = false;

  bool _hasPendingForce = false;

  @override
  MapInfoDto? build() {
    rankingApi = ref.watch(rankingApiProvider);
    return null;
  }

  void updateLatLong(double latitude, double longitude, double zoom) {
    _latitudeNew = latitude;
    _longitudeNew = longitude;
    _zoom = zoom;
  }

  double calculatedPrecision(double zoom) =>
      1.454 - (0.0908 * zoom).clamp(0.005, 2.0);

  Future<void> refetch({bool force = false}) async {
    if (_latitudeNew == null || _longitudeNew == null) return;

    if (_isFetching) {
      _hasPendingRequest = true;
      if (force) _hasPendingForce = true;
      return;
    }

    _isFetching = true;
    _hasPendingRequest = false;
    _hasPendingForce = false;

    try {
      await _performFetch(force: force);
    } finally {
      _isFetching = false;

      if (_hasPendingRequest) {
        final pendingForce = _hasPendingForce;
        _hasPendingRequest = false;
        _hasPendingForce = false;
        refetch(force: pendingForce);
      }
    }
  }

  Future<void> _performFetch({bool force = false}) async {
    final precision = calculatedPrecision(_zoom);
    final targetLat = _latitudeNew!;
    final targetLong = _longitudeNew!;

    if (force ||
        ((targetLat - _lat).abs() > precision) ||
        (targetLong - _long).abs() > precision) {
      final rankingApi = ref.read(rankingApiProvider);

      try {
        final mapInfo = await rankingApi.getMapInfo(
          latitude: targetLat,
          longitude: targetLong,
        );
        _logger.i("Fetched map info: $mapInfo");

        if (mapInfo != null && mapInfo.isNotEmpty) {
          _lat = targetLat;
          _long = targetLong;
          if (state?.gid2 != mapInfo.first.gid2) {
            state = mapInfo.first;
          }
        }
      } catch (e) {
        debugPrint(e.toString());
      }
    }
  }
}
