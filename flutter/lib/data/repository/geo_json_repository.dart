import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/geojson_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'geo_json_repository.g.dart';

@riverpod
int? zoomGeoLevel(Ref ref) {
  final zoom = ref.watch(mapZoomLevelProvider);
  if (zoom >= 11) {
    return 2;
  } else if (zoom >= 6) {
    return 1;
  } else if (zoom >= 3) {
    return 0;
  } else {
    return -1;
  }
}

@riverpod
(String? gid, String? name) zoomGid(Ref ref) {
  final zoom = ref.watch(zoomGeoLevelProvider);
  final region = ref.watch(districtServiceProvider);
  if (zoom == null) return (null, null);

  if (zoom == -1) {
    return ("world", "World");
  } else if (zoom == 0) {
    return (region?.gid0, region?.name0);
  } else if (zoom == 1) {
    return (region?.gid1, region?.name1);
  } else if (zoom == 2) {
    return (region?.gid2, region?.name2);
  } else {
    return (null, null);
  }
}

const _rankingPanDebounce = Duration(milliseconds: 350);
const _rankingCacheFreshness = Duration(minutes: 5);
const _maxCachedRankingEntries = 8;

final _rankingInitialLoadedProvider = Provider.autoDispose<Set<String>>(
  (_) => <String>{},
);

final _rankingBackgroundRefreshingProvider = Provider<Set<String>>((ref) {
  watchSession(ref);
  return <String>{};
});

SharedPreferences? _rankingPrefsOrNull(Ref ref) {
  try {
    return ref.read(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
    return null;
  }
}

Map<String, dynamic> _readRankingsMap(SharedPreferences prefs) {
  try {
    final raw = prefs.getString(GlobalDataRepository.cachedRankingsKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return Map<String, dynamic>.of(decoded);
  } catch (error, stack) {
    reportFailure(FailureSite.districtRanking, error, stack);
  }
  return {};
}

({DateTime fetchedAt, List<dynamic> rawItems, String encoded})?
_readCachedRanking(SharedPreferences? prefs, String cacheKey) {
  if (prefs == null) return null;
  final map = _readRankingsMap(prefs);
  final entry = map[cacheKey];
  if (entry is! Map) return null;
  final fetchedAtMs = entry['fetchedAtMs'];
  final items = entry['items'];
  if (fetchedAtMs is! num || items is! List) return null;
  return (
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(
      fetchedAtMs.toInt(),
      isUtc: true,
    ),
    rawItems: items,
    encoded: jsonEncode(items),
  );
}

Future<void> _writeCachedRanking(
  SharedPreferences? prefs,
  String cacheKey,
  List<dynamic> jsonItems,
) async {
  if (prefs == null) return;
  try {
    final map = _readRankingsMap(prefs);
    map.remove(cacheKey);
    map[cacheKey] = {
      'fetchedAtMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      'items': jsonItems,
    };
    while (map.length > _maxCachedRankingEntries) {
      map.remove(map.keys.first);
    }
    await prefs.setString(
      GlobalDataRepository.cachedRankingsKey,
      jsonEncode(map),
    );
  } catch (error, stack) {
    reportFailure(FailureSite.districtRanking, error, stack);
  }
}

Future<void> clearCachedRankings(WidgetRef ref) async {
  try {
    await ref
        .read(sharedPreferencesProvider)
        .remove(GlobalDataRepository.cachedRankingsKey);
  } catch (error, stack) {
    reportFailure(FailureSite.districtRanking, error, stack);
  }
  ref.invalidate(groupRankingProvider);
  ref.invalidate(userRankingProvider);
}

Future<List<GroupRankingDtoInner>?> _fetchGroupRanking(
  RankingApi rankingApi,
  int zoomLevel,
  String gid,
) async {
  if (zoomLevel == -1) {
    return await rankingApi.groupRanking();
  } else if (zoomLevel == 0) {
    return await rankingApi.groupRanking(gid0: gid);
  } else if (zoomLevel == 1) {
    return await rankingApi.groupRanking(gid1: gid);
  } else if (zoomLevel == 2) {
    return await rankingApi.groupRanking(gid2: gid);
  } else {
    return [];
  }
}

Future<List<UserRankingDtoInner>?> _fetchUserRanking(
  RankingApi rankingApi,
  int zoomLevel,
  String gid,
) async {
  if (zoomLevel == -1) {
    return await rankingApi.userRanking();
  } else if (zoomLevel == 0) {
    return await rankingApi.userRanking(gid0: gid);
  } else if (zoomLevel == 1) {
    return await rankingApi.userRanking(gid1: gid);
  } else if (zoomLevel == 2) {
    return await rankingApi.userRanking(gid2: gid);
  } else {
    return [];
  }
}

@riverpod
Future<List<GroupRankingDtoInner>?> groupRanking(Ref ref, String gid) async {
  final session = watchSession(ref);
  final rankingApi = ref.watch(rankingApiProvider);
  final zoomLevel = ref.watch(zoomGeoLevelProvider);

  if (zoomLevel == null) return [];

  final prefs = _rankingPrefsOrNull(ref);
  final cacheKey = 'group:$zoomLevel:$gid';
  final cached = _readCachedRanking(prefs, cacheKey);
  if (cached != null) {
    final items = GroupRankingDtoInner.listFromJson(cached.rawItems);
    final age = DateTime.now().toUtc().difference(cached.fetchedAt);
    if (age >= _rankingCacheFreshness) {
      final refreshing = ref.read(_rankingBackgroundRefreshingProvider);
      if (refreshing.add(cacheKey)) {
        unawaited(() async {
          try {
            final fresh = await _fetchGroupRanking(rankingApi, zoomLevel, gid);
            if (fresh != null && isCurrentSession(ref, session)) {
              final freshJson = fresh.map((item) => item.toJson()).toList();
              await _writeCachedRanking(prefs, cacheKey, freshJson);
              if (jsonEncode(freshJson) != cached.encoded && ref.mounted) {
                ref.invalidateSelf();
              }
            }
          } catch (error, stack) {
            reportFailure(FailureSite.districtRanking, error, stack);
          } finally {
            refreshing.remove(cacheKey);
          }
        }());
      }
    }
    return items;
  }

  final loaded = ref.read(_rankingInitialLoadedProvider);
  final isInitialFetch = loaded.add('group');
  if (!isInitialFetch) {
    var isCancelled = false;
    ref.onDispose(() => isCancelled = true);
    await Future<void>.delayed(_rankingPanDebounce);
    if (isCancelled) return null;
  }

  final result = await _fetchGroupRanking(rankingApi, zoomLevel, gid);
  if (result != null && isCurrentSession(ref, session)) {
    unawaited(
      _writeCachedRanking(
        prefs,
        cacheKey,
        result.map((item) => item.toJson()).toList(),
      ),
    );
  }
  return result;
}

@riverpod
Future<List<UserRankingDtoInner>?> userRanking(Ref ref, String gid) async {
  final session = watchSession(ref);
  final rankingApi = ref.watch(rankingApiProvider);
  final zoomLevel = ref.watch(zoomGeoLevelProvider);

  if (zoomLevel == null) return [];

  final prefs = _rankingPrefsOrNull(ref);
  final cacheKey = 'user:$zoomLevel:$gid';
  final cached = _readCachedRanking(prefs, cacheKey);
  if (cached != null) {
    final items = UserRankingDtoInner.listFromJson(cached.rawItems);
    final age = DateTime.now().toUtc().difference(cached.fetchedAt);
    if (age >= _rankingCacheFreshness) {
      final refreshing = ref.read(_rankingBackgroundRefreshingProvider);
      if (refreshing.add(cacheKey)) {
        unawaited(() async {
          try {
            final fresh = await _fetchUserRanking(rankingApi, zoomLevel, gid);
            if (fresh != null && isCurrentSession(ref, session)) {
              final freshJson = fresh.map((item) => item.toJson()).toList();
              await _writeCachedRanking(prefs, cacheKey, freshJson);
              if (jsonEncode(freshJson) != cached.encoded && ref.mounted) {
                ref.invalidateSelf();
              }
            }
          } catch (error, stack) {
            reportFailure(FailureSite.districtRanking, error, stack);
          } finally {
            refreshing.remove(cacheKey);
          }
        }());
      }
    }
    return items;
  }

  final loaded = ref.read(_rankingInitialLoadedProvider);
  final isInitialFetch = loaded.add('user');
  if (!isInitialFetch) {
    var isCancelled = false;
    ref.onDispose(() => isCancelled = true);
    await Future<void>.delayed(_rankingPanDebounce);
    if (isCancelled) return null;
  }

  final result = await _fetchUserRanking(rankingApi, zoomLevel, gid);
  if (result != null && isCurrentSession(ref, session)) {
    unawaited(
      _writeCachedRanking(
        prefs,
        cacheKey,
        result.map((item) => item.toJson()).toList(),
      ),
    );
  }
  return result;
}
