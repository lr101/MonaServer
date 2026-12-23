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
  // Versioned: cache clears in earlier releases kept the old watermark although
  // the data was gone. A new key makes those installations sync fully once.
  static const String lastSeenKey = "lastSeenKeyV2";
  static const String groupPinSyncPrefix = 'groupPinSync:';
  static const String bootstrapAchievementsPrefix =
      'bootstrap_achievements_v1_';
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
    final userId = cleanupPending ? null : await storage.read(key: userIdKey);
    final refreshToken = (cleanupPending || sessionExpiredFlag)
        ? null
        : await storage.read(key: tokenKey);
    String? accessToken;
    if (!cleanupPending && !sessionExpiredFlag) {
      try {
        accessToken = await storage.read(key: accessTokenKey);
      } catch (_) {
        accessToken = null;
      }
    }
    final cameras = discoverCamerasAtStartup
        ? await loadAvailableCameras(isWeb: kIsWeb)
        : const <CameraDescription>[];
    return GlobalDataDto(
      userId: userId,
      refreshToken: refreshToken,
      accessToken: accessToken,
      cameras: cameras,
    );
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
            key.startsWith(groupPinSyncPrefix) ||
            key.startsWith(bootstrapAchievementsPrefix))
          requirePreferenceWrite(preferences.remove(key)),
    ]);
  }

  Future<void> expireSession() async {
    final storage = ref.read(secureStorageProvider);
    // Either persisted signal prevents rejected credentials being restored.
    // Attempt both writes even if one store is temporarily unavailable.
    await Future.wait([
      requirePreferenceWrite(sharedPreferences.setBool(sessionExpired, true)),
      storage.delete(key: tokenKey),
      storage.delete(key: accessTokenKey),
    ]);
  }

  Future<void> logout() async {
    final storage = ref.read(secureStorageProvider);
    Future<void> clearPreferences() async {
      // SharedPreferences updates its in-memory map even when a platform write
      // fails. Reload durable keys so a retry cannot overlook a failed removal.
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
    // Write sequentially so flutter_secure_storage_web initializes its shared
    // WebCrypto key once on the first write instead of racing across writes.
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
