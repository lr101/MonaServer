import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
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

BootstrapSyncPayload _parseBootstrapPayload(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('Invalid bootstrap sync response');
  }
  return BootstrapSyncPayload.fromJsonMap(decoded);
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
    if (!kIsWeb && body.length >= _isolateDecodeThresholdBytes) {
      return await compute(_parseBootstrapPayload, body);
    }
    return _parseBootstrapPayload(body);
  }
}

typedef BootstrapSeedChanges = ({
  bool userXpChanged,
  Set<String> changedPinDesignGroupIds,
});

class BootstrapSeedCache {
  BootstrapSeedCache({this._sharedPreferences, this._userId});

  static String _achievementsStorageKey(String userId) =>
      '${GlobalDataRepository.bootstrapAchievementsPrefix}$userId';

  static String _userXpStorageKey(String userId) =>
      '${GlobalDataRepository.bootstrapUserXpPrefix}$userId';

  static String _pinDesignsStorageKey(String userId) =>
      '${GlobalDataRepository.bootstrapPinDesignsPrefix}$userId';

  final SharedPreferences? _sharedPreferences;
  final String? _userId;
  Completer<bool>? _pendingBootstrap;
  String? _seededUserId;
  UserXpDto? _userXp;
  List<UserAchievementsDtoInner>? _achievements;
  final Map<String, GroupPinDesignCatalogDto> _groupPinDesigns = {};
  final Set<String> _syncedGroupIds = {};
  bool _consumedPersistedXp = false;
  bool _consumedPersistedAchievements = false;
  final Set<String> _consumedPersistedDesignGroupIds = {};
  ({Set<String> groupIds, Map<String, GroupPinDesignCatalogDto> designs})?
  _persistedDesignsCache;
  String? _persistedDesignsUserId;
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

  BootstrapSeedChanges seed(BootstrapSyncPayload payload) {
    if (_disposed) {
      return (userXpChanged: false, changedPinDesignGroupIds: const {});
    }
    final userId = payload.user.userId;
    final previousXp = _readPersistedUserXp(userId);
    final userXpChanged =
        previousXp == null || !_sameUserXp(previousXp, payload.userXp);

    final previousDesigns = _readPersistedPinDesigns(userId);
    final nextGroupIds = {for (final group in payload.groups) group.id};
    final changedPinDesignGroupIds = <String>{};
    for (final groupId in nextGroupIds) {
      final prev = previousDesigns == null ||
              !previousDesigns.groupIds.contains(groupId)
          ? null
          : (previousDesigns.designs[groupId] ??
                GroupPinDesignCatalogDto(revision: 1));
      final next =
          payload.groupPinDesigns[groupId] ??
          GroupPinDesignCatalogDto(revision: 1);
      if (prev == null || !_samePinDesignCatalog(prev, next)) {
        changedPinDesignGroupIds.add(groupId);
      }
    }

    _seededUserId = userId;
    _userXp = payload.userXp;
    _consumedPersistedXp = true;
    unawaited(persistUserXp(userId, payload.userXp));

    if (!payload.achievementsUnchanged) {
      final list = List<UserAchievementsDtoInner>.unmodifiable(
        payload.achievements,
      );
      _achievements = list;
      _consumedPersistedAchievements = true;
      unawaited(persistAchievements(userId, list));
    } else {
      _achievements ??= _readPersistedAchievements(userId);
      _consumedPersistedAchievements = true;
    }

    _syncedGroupIds
      ..clear()
      ..addAll(nextGroupIds);
    _groupPinDesigns
      ..clear()
      ..addAll(payload.groupPinDesigns);
    _consumedPersistedDesignGroupIds.addAll(nextGroupIds);
    _persistedDesignsUserId = userId;
    _persistedDesignsCache = (
      groupIds: Set<String>.unmodifiable(nextGroupIds),
      designs: Map<String, GroupPinDesignCatalogDto>.unmodifiable(
        payload.groupPinDesigns,
      ),
    );
    unawaited(persistPinDesigns(userId, nextGroupIds, payload.groupPinDesigns));

    return (
      userXpChanged: userXpChanged,
      changedPinDesignGroupIds: changedPinDesignGroupIds,
    );
  }

  static bool _sameUserXp(UserXpDto a, UserXpDto b) =>
      a.totalXp == b.totalXp &&
      a.currentLevel == b.currentLevel &&
      a.currentLevelXp == b.currentLevelXp &&
      a.nextLevelXp == b.nextLevelXp;

  static bool _samePinDesignCatalog(
    GroupPinDesignCatalogDto a,
    GroupPinDesignCatalogDto b,
  ) => a.revision == b.revision && jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  Future<void> persistUserXp(String userId, UserXpDto xp) async {
    final prefs = _sharedPreferences;
    if (prefs == null || userId.isEmpty) return;
    try {
      final encoded = jsonEncode(xp.toJson());
      if (!await prefs.setString(_userXpStorageKey(userId), encoded)) {
        throw StateError('Preferences rejected the user XP');
      }
    } catch (error, stack) {
      reportFailure(FailureSite.xpRefresh, error, stack);
    }
  }

  UserXpDto? _readPersistedUserXp(String userId) {
    final prefs = _sharedPreferences;
    if (prefs == null || userId.isEmpty) return null;
    try {
      final raw = prefs.getString(_userXpStorageKey(userId));
      if (raw == null || raw.isEmpty) return null;
      return UserXpDto.fromJson(jsonDecode(raw));
    } catch (error, stack) {
      reportFailure(FailureSite.xpRefresh, error, stack);
      return null;
    }
  }

  UserXpDto? consumePersistedUserXp(String userId) {
    if (_disposed || _consumedPersistedXp) return null;
    final persisted = _readPersistedUserXp(userId);
    if (persisted == null) return null;
    _consumedPersistedXp = true;
    return persisted;
  }

  Future<void> persistAchievements(
    String userId,
    List<UserAchievementsDtoInner> items,
  ) async {
    final prefs = _sharedPreferences;
    if (prefs == null || userId.isEmpty) return;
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
    if (prefs == null || userId.isEmpty) return null;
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

  List<UserAchievementsDtoInner>? consumePersistedAchievements(String userId) {
    if (_disposed || _consumedPersistedAchievements) return null;
    final persisted = _readPersistedAchievements(userId);
    if (persisted == null) return null;
    _consumedPersistedAchievements = true;
    return persisted;
  }

  Future<void> persistPinDesigns(
    String userId,
    Set<String> groupIds,
    Map<String, GroupPinDesignCatalogDto> designs,
  ) async {
    final prefs = _sharedPreferences;
    if (prefs == null || userId.isEmpty) return;
    try {
      final encoded = jsonEncode({
        'groupIds': groupIds.toList(growable: false),
        'designs': {
          for (final entry in designs.entries) entry.key: entry.value.toJson(),
        },
      });
      if (!await prefs.setString(_pinDesignsStorageKey(userId), encoded)) {
        throw StateError('Preferences rejected the pin designs');
      }
    } catch (error, stack) {
      reportFailure(FailureSite.preferences, error, stack);
    }
  }

  ({Set<String> groupIds, Map<String, GroupPinDesignCatalogDto> designs})?
  _readPersistedPinDesigns(String userId) {
    if (_persistedDesignsUserId == userId && _persistedDesignsCache != null) {
      return _persistedDesignsCache;
    }
    final prefs = _sharedPreferences;
    if (prefs == null || userId.isEmpty) return null;
    try {
      final raw = prefs.getString(_pinDesignsStorageKey(userId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final rawGroupIds = decoded['groupIds'];
      final rawDesigns = decoded['designs'];
      final groupIds = <String>{
        if (rawGroupIds is List) ...rawGroupIds.whereType<String>(),
      };
      final designs = <String, GroupPinDesignCatalogDto>{};
      if (rawDesigns is Map) {
        for (final entry in rawDesigns.entries) {
          final key = entry.key;
          final parsed = GroupPinDesignCatalogDto.fromJson(entry.value);
          if (key is String && parsed != null) {
            designs[key] = parsed;
            groupIds.add(key);
          }
        }
      }
      final result = (
        groupIds: Set<String>.unmodifiable(groupIds),
        designs: Map<String, GroupPinDesignCatalogDto>.unmodifiable(designs),
      );
      _persistedDesignsUserId = userId;
      _persistedDesignsCache = result;
      return result;
    } catch (error, stack) {
      reportFailure(FailureSite.preferences, error, stack);
      return null;
    }
  }

  GroupPinDesignCatalogDto? consumePersistedGroupPinDesignCatalog(
    String userId,
    String groupId,
  ) {
    if (_disposed || _consumedPersistedDesignGroupIds.contains(groupId)) {
      return null;
    }
    final persisted = _readPersistedPinDesigns(userId);
    if (persisted == null || !persisted.groupIds.contains(groupId)) {
      return null;
    }
    _consumedPersistedDesignGroupIds.add(groupId);
    return persisted.designs[groupId] ?? GroupPinDesignCatalogDto(revision: 1);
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
    _consumedPersistedDesignGroupIds.add(groupId);
    final userId = _seededUserId ?? _userId;
    if (userId != null && userId.isNotEmpty) {
      final previous = _readPersistedPinDesigns(userId);
      final groupIds = <String>{...?previous?.groupIds, groupId};
      final designs = <String, GroupPinDesignCatalogDto>{
        ...?previous?.designs,
        groupId: catalog,
      };
      _persistedDesignsUserId = userId;
      _persistedDesignsCache = (
        groupIds: Set<String>.unmodifiable(groupIds),
        designs: Map<String, GroupPinDesignCatalogDto>.unmodifiable(designs),
      );
      unawaited(persistPinDesigns(userId, groupIds, designs));
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    finishBootstrap(succeeded: false);
    _userXp = null;
    _achievements = null;
    _groupPinDesigns.clear();
    _syncedGroupIds.clear();
    _consumedPersistedDesignGroupIds.clear();
    _persistedDesignsCache = null;
    _persistedDesignsUserId = null;
  }
}

final bootstrapSyncApiProvider = Provider<BootstrapSyncApi?>(
  (ref) => BootstrapSyncApi(ref.watch(openApiConfigProvider)),
);

final bootstrapSeedCacheProvider = Provider<BootstrapSeedCache>((ref) {
  final session = watchSession(ref);
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
  }
  final cache = BootstrapSeedCache(
    sharedPreferences: prefs,
    userId: session.userId,
  );
  ref.onDispose(cache.dispose);
  return cache;
});
