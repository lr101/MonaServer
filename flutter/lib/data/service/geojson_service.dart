import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'geojson_service.g.dart';

@Riverpod(keepAlive: true)
class DistrictService extends _$DistrictService {
  double _lat = 0;
  double _long = 0;
  double _zoom = 0;
  double? _latitudeNew;
  double? _longitudeNew;
  late RankingApi rankingApi;

  bool _isFetching = false;
  bool _hasPendingRequest = false;

  bool _hasPendingForce = false;

  @override
  MapInfoDto? build() {
    ref.watch(accountSessionProvider);
    rankingApi = ref.watch(rankingApiProvider);
    _lat = 0;
    _long = 0;
    return _readCachedMapInfo();
  }

  SharedPreferences? _prefsOrNull() {
    try {
      return ref.read(sharedPreferencesProvider);
    } catch (error, stack) {
      reportFailure(FailureSite.preferences, error, stack);
      return null;
    }
  }

  MapInfoDto? _readCachedMapInfo() {
    final prefs = _prefsOrNull();
    if (prefs == null) return null;
    try {
      final raw = prefs.getString(GlobalDataRepository.cachedMapInfoKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final lat = decoded['lat'];
      final lng = decoded['long'];
      final info = MapInfoDto.fromJson(decoded['mapInfo']);
      if (lat is num && lng is num && info != null) {
        _lat = lat.toDouble();
        _long = lng.toDouble();
        return info;
      }
    } catch (error, stack) {
      reportFailure(FailureSite.districtRanking, error, stack);
    }
    return null;
  }

  Future<void> _persistMapInfo(
    double lat,
    double lng,
    MapInfoDto info,
  ) async {
    final prefs = _prefsOrNull();
    if (prefs == null) return;
    try {
      await prefs.setString(
        GlobalDataRepository.cachedMapInfoKey,
        jsonEncode({'lat': lat, 'long': lng, 'mapInfo': info.toJson()}),
      );
    } catch (error, stack) {
      reportFailure(FailureSite.districtRanking, error, stack);
    }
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
        state == null ||
        ((targetLat - _lat).abs() > precision) ||
        (targetLong - _long).abs() > precision) {
      final rankingApi = ref.read(rankingApiProvider);

      try {
        final mapInfo = await rankingApi.getMapInfo(
          latitude: targetLat,
          longitude: targetLong,
        );

        if (mapInfo != null && mapInfo.isNotEmpty) {
          _lat = targetLat;
          _long = targetLong;
          unawaited(_persistMapInfo(targetLat, targetLong, mapInfo.first));
          if (state?.gid2 != mapInfo.first.gid2) {
            state = mapInfo.first;
          }
        }
      } catch (error, stack) {
        reportFailure(FailureSite.districtRanking, error, stack);
      }
    }
  }
}
