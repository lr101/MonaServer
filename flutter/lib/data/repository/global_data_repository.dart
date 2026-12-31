import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'global_data_repository.g.dart';

abstract class ISecureStorage {
  Future<void> write({required String key, required String value});
  Future<String?> read({required String key});
  Future<void> delete({required String key});
}

class SecureStorage implements ISecureStorage {
  const SecureStorage();

  static const _storage = FlutterSecureStorage();

  @override
  Future<void> write({required String key, required String value}) async {
    await _storage.write(key: key, value: value);
  }

  @override
  Future<String?> read({required String key}) async {
    return await _storage.read(key: key);
  }

  @override
  Future<void> delete({required String key}) async {
    await _storage.delete(key: key);
  }
}

@Riverpod(keepAlive: true)
ISecureStorage secureStorage(Ref ref) => const SecureStorage();

Future<List<CameraDescription>> loadAvailableCameras({
  required bool isWeb,
  Future<List<CameraDescription>> Function()? loader,
}) async {
  if (isWeb) return const <CameraDescription>[];
  try {
    return await (loader ?? availableCameras)();
  } catch (_) {
    return const <CameraDescription>[];
  }
}

class GlobalDataRepository {
  final Ref ref;

  late SharedPreferences sharedPreferences;

  static const String accountCleanupPending = 'accountCleanupPending';
  static const String sessionExpired = 'sessionExpired';
  static const String usernameKey = "username";
  static const String userIdKey = "userId";
  static const String tokenKey = "auth";
  static const String accessTokenKey = "accessToken";
  static const String offlineKeyValue = "offlineKeyValue";
  static const String themeKey = "themeKey";
  static const String orderKey = "orderKey";
  static const String langKey = "langKey";
  static const String expandKey = "expandKey";
  static const String lastSeenKey = "lastSeenKeyV2";
  static const String groupPinSyncPrefix = 'groupPinSync:';
  static const String bootstrapAchievementsPrefix =
      'bootstrap_achievements_v1_';
  static const String bootstrapUserXpPrefix = 'bootstrap_user_xp_v1_';
  static const String bootstrapPinDesignsPrefix = 'bootstrap_pin_designs_v1_';
  static const String cachedMapInfoKey = 'cached_map_info_v1';
  static const String cachedRankingsKey = 'cached_rankings_v1';
  static const String suppliedImageUrlsPrefix = 'supplied_image_urls_v1_';
  static const String photoHistoryVerifiedPrefix = 'photo_history_verified_v1_';
  static const String mapApiKey = "mapApiKey";
  static const String mapStyle = "mapStyle";
  static const String notice0 = "notice0";
  static const String cameraTorch = "cameraTorch";
  static const String lastKnownLat = "lastKnownLat";
  static const String lastKnownLong = "lastKnownLong";
  static const String lastReviewKey = "lastReviewKey";
  static const String isNotificationEnabledKey = "isNotificationEnabledKey";

  GlobalDataRepository({required this.ref}) {
    sharedPreferences = ref.watch(sharedPreferencesProvider);
  }

  static Future<GlobalDataDto> get(
    SharedPreferences sharedPreferences,
    ISecureStorage storage, {
    bool discoverCamerasAtStartup = false,
  }) async {
    final cleanupPending =
        sharedPreferences.getBool(accountCleanupPending) == true;
    final sessionExpiredFlag =
        sharedPreferences.getBool(sessionExpired) == true;
    final readTokens = !cleanupPending && !sessionExpiredFlag;
    final (userId, refreshToken, accessToken, cameras) = await (
      cleanupPending ? Future<String?>.value() : storage.read(key: userIdKey),
      readTokens ? storage.read(key: tokenKey) : Future<String?>.value(),
      readTokens
          ? _readAccessTokenBestEffort(storage)
          : Future<String?>.value(),
      discoverCamerasAtStartup
          ? loadAvailableCameras(isWeb: kIsWeb)
          : Future<List<CameraDescription>>.value(const <CameraDescription>[]),
    ).wait;
    return GlobalDataDto(
      userId: userId,
      refreshToken: refreshToken,
      accessToken: accessToken,
      cameras: cameras,
    );
  }

  static Future<String?> _readAccessTokenBestEffort(
    ISecureStorage storage,
  ) async {
    try {
      return await storage.read(key: accessTokenKey);
    } catch (error, stack) {
      reportFailure(FailureSite.accessTokenStorage, error, stack);
      return null;
    }
  }

  static Future<void> requirePreferenceWrite(Future<bool> result) async {
    if (!await result) {
      throw StateError('Could not persist account preferences');
    }
  }

  static Future<void> resetSyncState(SharedPreferences preferences) async {
    await Future.wait([
      for (final key in preferences.getKeys())
        if (key == lastSeenKey ||
            key == cachedMapInfoKey ||
            key == cachedRankingsKey ||
            key.startsWith(groupPinSyncPrefix) ||
            key.startsWith(bootstrapAchievementsPrefix) ||
            key.startsWith(bootstrapUserXpPrefix) ||
            key.startsWith(bootstrapPinDesignsPrefix) ||
            key.startsWith(suppliedImageUrlsPrefix) ||
            key.startsWith(photoHistoryVerifiedPrefix))
          requirePreferenceWrite(preferences.remove(key)),
    ]);
  }

  Future<void> expireSession() async {
    final storage = ref.read(secureStorageProvider);
    await Future.wait([
      requirePreferenceWrite(sharedPreferences.setBool(sessionExpired, true)),
      storage.delete(key: tokenKey),
      storage.delete(key: accessTokenKey),
    ]);
  }

  Future<void> logout() async {
    final storage = ref.read(secureStorageProvider);
    Future<void> clearPreferences() async {
      // External: SharedPreferences updates memory even when the platform write fails, so reload before retrying a removal.
      await sharedPreferences.reload();
      await Future.wait([
        for (final key in sharedPreferences.getKeys())
          if (key != accountCleanupPending)
            requirePreferenceWrite(sharedPreferences.remove(key)),
      ]);
    }

    await Future.wait([
      clearPreferences(),
      storage.delete(key: usernameKey),
      storage.delete(key: userIdKey),
      storage.delete(key: tokenKey),
      storage.delete(key: accessTokenKey),
    ]);
  }

  Future<void> login(
    String username,
    String userId,
    String token, {
    String? accessToken,
  }) async {
    final storage = ref.watch(secureStorageProvider);
    // External: flutter_secure_storage_web creates its key on the first write and races when writes overlap.
    await storage.write(key: usernameKey, value: username);
    await storage.write(key: userIdKey, value: userId);
    await storage.write(key: tokenKey, value: token);
    if (accessToken != null && accessToken.isNotEmpty) {
      await storage.write(key: accessTokenKey, value: accessToken);
    } else {
      await storage.delete(key: accessTokenKey);
    }
    await requirePreferenceWrite(sharedPreferences.remove(sessionExpired));
  }
}

@Riverpod(keepAlive: true)
GlobalDataRepository globalDataRepository(Ref ref) =>
    GlobalDataRepository(ref: ref);

@Riverpod(keepAlive: true)
GlobalDataDto globalDataOnce(Ref ref) => throw UnimplementedError();
