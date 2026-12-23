import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BootstrapSyncPayload {
  const BootstrapSyncPayload({
    required this.syncCursor,
    required this.fullSync,
    required this.user,
    required this.userProfileImage,
    required this.userProfileImageSmall,
    required this.userXp,
    required this.userLikeCount,
    required this.achievements,
    this.achievementsUnchanged = false,
    required this.groups,
    required this.groupPinDesigns,
    required this.pins,
    required this.profilePinIds,
    required this.deletedPins,
  });

  final DateTime syncCursor;
  final bool fullSync;
  final UserInfoDto user;
  final String? userProfileImage;
  final String? userProfileImageSmall;
  final UserXpDto userXp;
  final int userLikeCount;
  final List<UserAchievementsDtoInner> achievements;
  final bool achievementsUnchanged;
  final List<GroupDto> groups;
  final Map<String, GroupPinDesignCatalogDto> groupPinDesigns;
  final List<PinWithOptionalImageDto> pins;
  final List<String> profilePinIds;
  final List<String> deletedPins;

  static BootstrapSyncPayload fromJsonMap(Map<String, Object?> data) {
    final syncCursorRaw = data['syncCursor'];
    final syncCursor = syncCursorRaw is String
        ? DateTime.tryParse(syncCursorRaw)?.toUtc()
        : null;
    if (syncCursor == null) {
      throw const FormatException('Missing bootstrap syncCursor');
    }
    final user = UserInfoDto.fromJson(data['user']);
    final userXp = UserXpDto.fromJson(data['userXp']);
    if (user == null || userXp == null) {
      throw const FormatException('Incomplete bootstrap user state');
    }
    final rawDesigns = data['groupPinDesigns'];
    final groupPinDesigns = <String, GroupPinDesignCatalogDto>{};
    if (rawDesigns is Map) {
      for (final entry in rawDesigns.entries) {
        final key = entry.key;
        final parsed = GroupPinDesignCatalogDto.fromJson(entry.value);
        if (key is String && parsed != null) {
          groupPinDesigns[key] = parsed;
        }
      }
    }
    final rawLikeCount = data['userLikeCount'];
    final userLikeCount = rawLikeCount is num ? rawLikeCount.toInt() : 0;
    return BootstrapSyncPayload(
      syncCursor: syncCursor,
      fullSync: data['fullSync'] == true,
      user: user,
      userProfileImage: data['userProfileImage'] is String
          ? data['userProfileImage']! as String
          : null,
      userProfileImageSmall: data['userProfileImageSmall'] is String
          ? data['userProfileImageSmall']! as String
          : null,
      userXp: userXp,
      userLikeCount: userLikeCount,
      achievements: UserAchievementsDtoInner.listFromJson(data['achievements']),
      achievementsUnchanged: data['achievementsUnchanged'] == true,
      groups: GroupDto.listFromJson(data['groups']),
      groupPinDesigns: groupPinDesigns,
      pins: PinWithOptionalImageDto.listFromJson(data['pins']),
      profilePinIds: (data['profilePinIds'] is List)
          ? (data['profilePinIds']! as List).whereType<String>().toList(
              growable: false,
            )
          : const [],
      deletedPins: (data['deletedPins'] is List)
          ? (data['deletedPins']! as List).whereType<String>().toList(
              growable: false,
            )
          : const [],
    );
  }
}

Map<String, Object?> _decodeBootstrapJsonObject(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('Invalid bootstrap sync response');
  }
  return decoded;
}

class BootstrapSyncApi {
  BootstrapSyncApi(this.client);

  final ApiClient client;
  bool _unsupported = false;

  static const int _isolateDecodeThresholdBytes = 32 * 1024;

  Future<BootstrapSyncPayload> fetch({DateTime? since}) async {
    if (_unsupported) {
      throw ApiException(404, 'Bootstrap sync endpoint unsupported');
    }
    final response = await client.invokeAPI(
      '/api/v3/sync/bootstrap',
      'GET',
      [if (since != null) QueryParam('since', since.toUtc().toIso8601String())],
      null,
      {},
      {},
      'application/json',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 404 ||
          response.statusCode == 405 ||
          response.statusCode == 501) {
        _unsupported = true;
      }
      throw ApiException(response.statusCode, response.body);
    }
    final body = response.body;
    final Map<String, Object?> decoded;
    if (!kIsWeb && body.length >= _isolateDecodeThresholdBytes) {
      decoded = await compute(_decodeBootstrapJsonObject, body);
    } else {
      decoded = _decodeBootstrapJsonObject(body);
    }
    return BootstrapSyncPayload.fromJsonMap(decoded);
  }
}

class BootstrapSeedCache {
  BootstrapSeedCache({this._sharedPreferences});

  static String _achievementsStorageKey(String userId) =>
      'bootstrap_achievements_v1_$userId';

  final SharedPreferences? _sharedPreferences;
  Completer<bool>? _pendingBootstrap;
  String? _seededUserId;
  UserXpDto? _userXp;
  List<UserAchievementsDtoInner>? _achievements;
  final Map<String, GroupPinDesignCatalogDto> _groupPinDesigns = {};
  final Set<String> _syncedGroupIds = {};
  bool _disposed = false;

  bool get isBootstrapping =>
      _pendingBootstrap != null && !_pendingBootstrap!.isCompleted;

  void beginBootstrap() {
    if (_disposed) return;
    if (_pendingBootstrap == null || _pendingBootstrap!.isCompleted) {
      _pendingBootstrap = Completer<bool>();
    }
  }

  void finishBootstrap({required bool succeeded}) {
    final pending = _pendingBootstrap;
    if (pending != null && !pending.isCompleted) {
      pending.complete(succeeded);
    }
  }

  Future<bool> waitForPendingBootstrap() {
    final pending = _pendingBootstrap;
    if (pending == null) return Future<bool>.value(false);
    return pending.future;
  }

  void seed(BootstrapSyncPayload payload) {
    if (_disposed) return;
    final userId = payload.user.userId;
    _seededUserId = userId;
    _userXp = payload.userXp;
    if (!payload.achievementsUnchanged) {
      final list = List<UserAchievementsDtoInner>.unmodifiable(
        payload.achievements,
      );
      _achievements = list;
      unawaited(persistAchievements(userId, list));
    } else {
      _achievements ??= _readPersistedAchievements(userId);
    }
    _syncedGroupIds
      ..clear()
      ..addAll(payload.groups.map((group) => group.id));
    _groupPinDesigns
      ..clear()
      ..addAll(payload.groupPinDesigns);
  }

  Future<void> persistAchievements(
    String userId,
    List<UserAchievementsDtoInner> items,
  ) async {
    final prefs = _sharedPreferences;
    if (prefs == null) return;
    try {
      final encoded = jsonEncode(
        items.map((item) => item.toJson()).toList(growable: false),
      );
      if (!await prefs.setString(_achievementsStorageKey(userId), encoded)) {
        throw StateError('Preferences rejected the achievements');
      }
    } catch (error, stack) {
      reportFailure(FailureSite.achievementCache, error, stack);
    }
  }

  List<UserAchievementsDtoInner>? _readPersistedAchievements(String userId) {
    final prefs = _sharedPreferences;
    if (prefs == null) return null;
    try {
      final raw = prefs.getString(_achievementsStorageKey(userId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final list = UserAchievementsDtoInner.listFromJson(decoded);
      return List<UserAchievementsDtoInner>.unmodifiable(list);
    } catch (error, stack) {
      reportFailure(FailureSite.achievementCache, error, stack);
      return null;
    }
  }

  UserXpDto? consumeUserXp(String userId) {
    if (_seededUserId != userId) return null;
    final xp = _userXp;
    _userXp = null;
    return xp;
  }

  List<UserAchievementsDtoInner>? consumeAchievements(String userId) {
    if (_seededUserId != userId) return null;
    final items = _achievements;
    _achievements = null;
    return items;
  }

  GroupPinDesignCatalogDto? consumeGroupPinDesignCatalog(String groupId) {
    if (!_syncedGroupIds.remove(groupId)) return null;
    final custom = _groupPinDesigns.remove(groupId);
    if (custom != null) return custom;
    return GroupPinDesignCatalogDto(revision: 1);
  }

  void updateGroupPinDesignCatalog(
    String groupId,
    GroupPinDesignCatalogDto catalog,
  ) {
    if (_disposed) return;
    _syncedGroupIds.add(groupId);
    _groupPinDesigns[groupId] = catalog;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    finishBootstrap(succeeded: false);
    _userXp = null;
    _achievements = null;
    _groupPinDesigns.clear();
    _syncedGroupIds.clear();
  }
}

final bootstrapSyncApiProvider = Provider<BootstrapSyncApi?>(
  (ref) => BootstrapSyncApi(ref.watch(openApiConfigProvider)),
);

final bootstrapSeedCacheProvider = Provider<BootstrapSeedCache>((ref) {
  watchSession(ref);
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
  }
  final cache = BootstrapSeedCache(sharedPreferences: prefs);
  ref.onDispose(cache.dispose);
  return cache;
});
