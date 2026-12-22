import 'dart:async';
import 'dart:typed_data';

import 'package:buff_lisa/app/lifecycle/connectivity_source.dart';
import 'package:buff_lisa/app/lifecycle/sync_lifecycle.dart';
import 'package:buff_lisa/core/sync/network_connectivity.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/repository/group_repository.dart';
import 'package:buff_lisa/data/repository/pending_pin_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/repository/user_pins_repository.dart';
import 'package:buff_lisa/data/repository/user_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/like_service.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/map_home/data/pin_cluster_index.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ManualConnectivity implements NetworkConnectivity {
  _ManualConnectivity(this._online);

  final _controller = StreamController<bool>.broadcast();
  bool _online;

  void setOnline(bool online) {
    _online = online;
    _controller.add(online);
  }

  @override
  Future<bool> isOnline() async => _online;

  @override
  Stream<bool> get onStatusChanged => _controller.stream;

  Future<void> close() => _controller.close();
}

class _FakeBootstrapApi extends BootstrapSyncApi {
  _FakeBootstrapApi(this.handler) : super(ApiClient());

  final Future<BootstrapSyncPayload> Function(DateTime? since) handler;
  final List<DateTime?> requestedSince = [];

  @override
  Future<BootstrapSyncPayload> fetch({DateTime? since}) {
    requestedSince.add(since);
    return handler(since);
  }
}

class _CountingUsersApi extends UsersApi {
  int getUserCalls = 0;
  int getUserXpCalls = 0;
  int getUserAchievementsCalls = 0;

  @override
  Future<UserInfoDto?> getUser(String userId) async {
    getUserCalls++;
    return UserInfoDto(userId: userId, username: 'fallback');
  }

  @override
  Future<UserXpDto?> getUserXp(String userId) async {
    getUserXpCalls++;
    return UserXpDto(
      totalXp: 999,
      currentLevel: 5,
      currentLevelXp: 10,
      nextLevelXp: 100,
    );
  }

  @override
  Future<List<UserAchievementsDtoInner>?> getUserAchievements(
    String userId,
  ) async {
    getUserAchievementsCalls++;
    return const [];
  }
}

class _CountingLikesApi extends LikesApi {
  int getUserLikesCalls = 0;

  @override
  Future<UserLikesDto?> getUserLikes(String userId) async {
    getUserLikesCalls++;
    return UserLikesDto(likeCount: 0);
  }
}

class _CountingPinDesignsApi extends GroupPinDesignsApi {
  int getCatalogCalls = 0;

  @override
  Future<GroupPinDesignCatalogDto?> getGroupPinDesignCatalog(
    String groupId,
  ) async {
    getCatalogCalls++;
    return GroupPinDesignCatalogDto(revision: 1, designs: const []);
  }
}

class _CountingPinsApi extends PinsApi {
  int syncCalls = 0;
  int getPinImagesByIdsCalls = 0;
  final List<String?> createdIdempotencyKeys = [];

  @override
  Future<PinWithOptionalImageDto?> createPin(
    PinRequestDto pinRequestDto, {
    String? idempotencyKey,
  }) async {
    createdIdempotencyKeys.add(idempotencyKey);
    return PinWithOptionalImageDto(
      id: 'server-${idempotencyKey ?? createdIdempotencyKeys.length}',
      latitude: pinRequestDto.latitude,
      longitude: pinRequestDto.longitude,
      creationDate: pinRequestDto.creationDate ?? DateTime.now().toUtc(),
      creationUser: 'alice',
      groupId: pinRequestDto.groupId,
      title: pinRequestDto.title,
      description: pinRequestDto.description,
    );
  }

  @override
  Future<SyncDto?> callSync({DateTime? lastSeen}) async {
    syncCalls++;
    return SyncDto(groupUpdates: []);
  }

  @override
  Future<PinsSyncDto?> getPinImagesByIds({
    List<String>? ids,
    String? groupId,
    String? userId,
    bool? withImage,
    int? compression,
    int? height,
    int? page,
    int? size,
    DateTime? updatedAfter,
    DateTime? beforeCreationDate,
    String? beforeId,
  }) async {
    getPinImagesByIdsCalls++;
    return PinsSyncDto(items: const []);
  }
}

BootstrapSyncPayload _makePayload({
  required DateTime cursor,
  required int groupCount,
  required int pinsPerGroup,
  bool fullSync = true,
  List<String> deletedPins = const [],
}) {
  final groups = List.generate(
    groupCount,
    (g) => GroupDto(
      id: 'group-$g',
      name: 'Group $g',
      visibility: 0,
      pinStyle: g == 0 ? GroupDtoPinStyleEnum.aurora : GroupDtoPinStyleEnum.classic,
      profileImageSmall: 'https://objects.test/groups/group-$g/small.png',
    ),
  );
  final pins = <PinWithOptionalImageDto>[];
  final profilePinIds = <String>[];
  for (var g = 0; g < groupCount; g++) {
    for (var p = 0; p < pinsPerGroup; p++) {
      final id = 'pin-$g-$p';
      final isMine = p == 0;
      if (isMine) profilePinIds.add(id);
      pins.add(
        PinWithOptionalImageDto(
          id: id,
          latitude: 49.0 + g * 0.01 + p * 0.0001,
          longitude: 8.2 + g * 0.01,
          creationDate: DateTime.utc(2026, 1, 1).add(Duration(minutes: g * 100 + p)),
          creationUser: isMine ? 'alice' : 'bob',
          groupId: 'group-$g',
          title: 'Pin $g-$p',
          imageBlurhash: 'LEHV6nWB2yk8pyo0',
        ),
      );
    }
  }
  return BootstrapSyncPayload(
    syncCursor: cursor,
    fullSync: fullSync,
    user: UserInfoDto(userId: 'alice', username: 'Alice', description: 'Bio'),
    userProfileImage: 'https://objects.test/users/alice/profile.png',
    userProfileImageSmall: 'https://objects.test/users/alice/profile_small.png',
    userXp: UserXpDto(
      totalXp: 120,
      currentLevel: 3,
      currentLevelXp: 20,
      nextLevelXp: 100,
    ),
    userLikeCount: 42,
    achievements: [
      UserAchievementsDtoInner(
        achievementId: 3,
        name: 'Creator',
        description: 'Add two sticks.',
        track: 'sticks',
        difficulty: 'easy',
        claimed: false,
        claimable: true,
        currentValue: 10,
        thresholdValue: 2,
        thresholdUp: true,
      ),
    ],
    groups: groups,
    groupPinDesigns: {
      'group-0': GroupPinDesignCatalogDto(revision: 2, designs: const []),
    },
    pins: pins,
    profilePinIds: profilePinIds,
    deletedPins: deletedPins,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dotenv.loadFromString(envString: 'API_HOST=http://localhost');
  });

  test(
    'cold bootstrap hydrates all startup providers in 1 request and 1 atomic Drift emission',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final usersApi = _CountingUsersApi();
      final likesApi = _CountingLikesApi();
      final pinDesignsApi = _CountingPinDesignsApi();
      final pinsApi = _CountingPinsApi();
      final cursor1 = DateTime.utc(2026, 12, 22, 11, 0, 0);
      final gate = Completer<BootstrapSyncPayload>();
      final bootstrapApi = _FakeBootstrapApi((_) => gate.future);

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          driftRepoProvider.overrideWithValue(db),
          globalDataOnceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'alice',
              refreshToken: 'alice-refresh',
              cameras: [],
            ),
          ),
          bootstrapSyncApiProvider.overrideWithValue(bootstrapApi),
          userApiProvider.overrideWithValue(usersApi),
          likeApiProvider.overrideWithValue(likesApi),
          groupPinDesignsApiProvider.overrideWithValue(pinDesignsApi),
          pinApiProvider.overrideWithValue(pinsApi),
          batchReadCoalescerProvider.overrideWithValue(
            BatchReadCoalescer(
              read: (_) async =>
                  throw StateError('BatchRead should not be called during bootstrap'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Keep SyncingService alive just like AppSyncLifecycle / SyncCoordinator.
      final syncSub = container.listen(syncingServiceProvider, (_, _) {});
      addTearDown(syncSub.close);

      // Observe group stream emissions to verify atomic single-transaction batching.
      final groupEmissions = <int>[];
      final groupSub = container.listen(userGroupServiceProvider, (_, next) {
        if (next.hasValue) groupEmissions.add(next.value!.length);
      }, fireImmediately: true);
      addTearDown(groupSub.close);
      await container.read(userGroupServiceProvider.future);
      groupEmissions.clear();

      // Start bootstrap sync, and simultaneously mount MapTopBar + MapHome + Profile providers.
      final syncFuture = container
          .read(syncingServiceProvider.notifier)
          .syncToBackend();
      await Future<void>.delayed(Duration.zero);

      final xpFuture = container.read(userXpProvider('alice').future);
      final achFuture = container.read(achievementsProvider.future);
      final likesFuture = container.read(userLikeServiceProvider('alice').future);
      final design0Future = container.read(
        groupPinDesignCatalogProvider('group-0').future,
      );
      final userSub = container.listen(
        userServiceProvider('alice'),
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(userSub.close);

      // Complete the single consolidated bootstrap response (10 groups, 500 pins).
      gate.complete(_makePayload(cursor: cursor1, groupCount: 10, pinsPerGroup: 50));
      await syncFuture;

      final xp = await xpFuture;
      final achievements = await achFuture;
      final likes = await likesFuture;
      final design0 = await design0Future;

      expect(bootstrapApi.requestedSince, [null]);
      expect(xp?.totalXp, 120);
      expect(achievements, hasLength(1));
      expect(likes.likeCount, 42);
      expect(design0?.revision, 2);

      // Zero redundant per-resource API calls!
      expect(usersApi.getUserCalls, 0);
      expect(usersApi.getUserXpCalls, 0);
      expect(usersApi.getUserAchievementsCalls, 0);
      expect(likesApi.getUserLikesCalls, 0);
      expect(pinDesignsApi.getCatalogCalls, 0);
      expect(pinsApi.syncCalls, 0);
      expect(pinsApi.getPinImagesByIdsCalls, 0);

      // Verify local map pins load from SQLite without triggering per-group REST calls.
      final activePins = container.read(pinGroupLocalPinsProvider('group-0'));
      await Future<void>.delayed(Duration.zero);
      expect(pinsApi.getPinImagesByIdsCalls, 0);
      expect(
        await container.read(pinRepositoryProvider).getPinsByGroup('group-0').first,
        hasLength(50),
      );
      expect(activePins, isA<List<PinEntity>>());

      // Verify all 10 groups arrived in ONE atomic emission (no 10-step stutter!).
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(groupEmissions, [10]);

      // Verify presigned avatar URLs were registered.
      final registry = container.read(suppliedImageUrlRegistryProvider);
      expect(
        registry.lookup(BatchReadKind.userImageSmall, 'alice'),
        'https://objects.test/users/alice/profile_small.png',
      );
      expect(
        registry.lookup(BatchReadKind.groupImageSmall, 'group-0'),
        'https://objects.test/groups/group-0/small.png',
      );

      // Verify user profile index and lastSeen server cursor persisted.
      final storedProfile = await container
          .read(userPinsRepositoryProvider)
          .get('alice');
      expect(storedProfile?.pins, hasLength(10));
      expect(
        container.read(lastSeenProvider(GlobalDataRepository.lastSeenKey)),
        cursor1,
      );

      // Subsequent explicit invalidation hits live API (one-shot seed semantics).
      container.invalidate(userXpProvider('alice'));
      final refreshedXp = await container.read(userXpProvider('alice').future);
      expect(usersApi.getUserXpCalls, 1);
      expect(refreshedXp?.totalXp, 999);
    },
  );

  test(
    'warm restart hydrates persisted achievements when bootstrap reports achievementsUnchanged',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      // First session seeds and persists achievements.
      final firstCache = BootstrapSeedCache(sharedPreferences: prefs);
      final cursor1 = DateTime.utc(2026, 12, 22, 11, 0, 0);
      firstCache.seed(_makePayload(cursor: cursor1, groupCount: 1, pinsPerGroup: 1));
      expect(firstCache.consumeAchievements('alice'), hasLength(1));
      firstCache.dispose();

      // Fresh app restart / browser reload with empty in-memory cache receives
      // an incremental delta payload with achievementsUnchanged: true.
      final secondCache = BootstrapSeedCache(sharedPreferences: prefs);
      secondCache.seed(
        BootstrapSyncPayload(
          syncCursor: cursor1.add(const Duration(minutes: 5)),
          fullSync: false,
          user: UserInfoDto(userId: 'alice', username: 'Alice'),
          userProfileImage: null,
          userProfileImageSmall: null,
          userXp: UserXpDto(
            totalXp: 120,
            currentLevel: 3,
            currentLevelXp: 20,
            nextLevelXp: 100,
          ),
          userLikeCount: 42,
          achievements: const [],
          achievementsUnchanged: true,
          groups: const [],
          groupPinDesigns: const {},
          pins: const [],
          profilePinIds: const [],
          deletedPins: const [],
        ),
      );

      final hydrated = secondCache.consumeAchievements('alice');
      expect(hydrated, isNotNull);
      expect(hydrated, hasLength(1));
      expect(hydrated!.first.name, 'Creator');
      secondCache.dispose();
    },
  );

  test(
    'falls back cleanly to legacy sync when server returns 404 for bootstrap',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final pinsApi = _CountingPinsApi();
      final bootstrapApi = _FakeBootstrapApi(
        (_) async => throw ApiException(404, 'Not Found'),
      );

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          driftRepoProvider.overrideWithValue(db),
          globalDataOnceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'alice',
              refreshToken: 'alice-refresh',
              cameras: [],
            ),
          ),
          bootstrapSyncApiProvider.overrideWithValue(bootstrapApi),
          pinApiProvider.overrideWithValue(pinsApi),
          userApiProvider.overrideWithValue(_CountingUsersApi()),
        ],
      );
      addTearDown(container.dispose);

      final syncSub = container.listen(syncingServiceProvider, (_, _) {});
      addTearDown(syncSub.close);

      await container.read(syncingServiceProvider.notifier).syncToBackend();
      expect(container.read(syncingServiceProvider), SyncState.finished);
      expect(pinsApi.syncCalls, 1);
    },
  );

  test(
    'PinClusterIndex.reuseGeometryIfUnchanged avoids re-clustering on metadata-only updates',
    () {
      final basePins = List.generate(
        200,
        (i) => PinEntity(
          pinId: 'pin-$i',
          latitude: 49.0 + i * 0.001,
          longitude: 8.2 + (i % 10) * 0.001,
          creationDate: DateTime.utc(2026, 1, 1),
          title: 'Initial $i',
          creator: 'alice',
          groupId: 'group-${i % 5}',
          ttl: DateTime.utc(2026, 1, 1),
          onlySession: false,
        ),
      );

      final index = PinClusterIndex.build(basePins);

      // Identical pins return exact same instance.
      expect(identical(index.reuseGeometryIfUnchanged(basePins), index), isTrue);

      // Metadata-only update reuses spatial levels without re-clustering.
      final metadataUpdated = [
        for (final pin in basePins)
          PinEntity(
            pinId: pin.pinId,
            latitude: pin.latitude,
            longitude: pin.longitude,
            creationDate: pin.creationDate,
            title: 'Updated ${pin.pinId}',
            creator: pin.creator,
            groupId: pin.groupId,
            isGone: pin.pinId == 'pin-0',
            ttl: pin.ttl,
            onlySession: false,
          ),
      ];
      final reused = index.reuseGeometryIfUnchanged(metadataUpdated);
      expect(reused, isNotNull);
      expect(reused!.pinById('pin-0')?.isGone, isTrue);
      expect(reused.pinById('pin-0')?.title, 'Updated pin-0');

      // Geometry change returns null to trigger full rebuild.
      final moved = [...basePins];
      moved[0] = PinEntity(
        pinId: 'pin-0',
        latitude: 50.0,
        longitude: 9.0,
        creationDate: DateTime.utc(2026, 1, 1),
        creator: 'alice',
        groupId: 'group-0',
        ttl: DateTime.utc(2026, 1, 1),
        onlySession: false,
      );
      expect(index.reuseGeometryIfUnchanged(moved), isNull);
    },
  );

  testWidgets(
    'offline pin stored while disconnected uploads automatically when connectivity returns',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      final connectivity = _ManualConnectivity(true);
      addTearDown(connectivity.close);

      final usersApi = _CountingUsersApi();
      final pinsApi = _CountingPinsApi();
      final cursor = DateTime.utc(2026, 12, 22, 12, 0, 0);
      var bootstrapCalls = 0;
      final bootstrapApi = _FakeBootstrapApi((since) async {
        bootstrapCalls++;
        return _makePayload(
          cursor: cursor.add(Duration(minutes: bootstrapCalls)),
          groupCount: 1,
          pinsPerGroup: 1,
          fullSync: since == null,
        );
      });

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          driftRepoProvider.overrideWithValue(db),
          globalDataOnceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'alice',
              refreshToken: 'alice-refresh',
              cameras: [],
            ),
          ),
          bootstrapSyncApiProvider.overrideWithValue(bootstrapApi),
          userApiProvider.overrideWithValue(usersApi),
          pinApiProvider.overrideWithValue(pinsApi),
          networkConnectivityProvider.overrideWithValue(connectivity),
        ],
      );

      await tester.runAsync(() async {
        try {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const AppSyncLifecycle(child: SizedBox()),
            ),
          );
          // Wait for initial bootstrap to complete.
          for (var i = 0; i < 50 && bootstrapCalls < 1; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(bootstrapCalls, 1);

          // Go offline and enqueue an offline pin in the durable outbox.
          connectivity.setOnline(false);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          final pendingRepo = container.read(pendingPinRepositoryProvider);
          await pendingRepo.enqueue(
            PinEntity(
              pinId: 'offline-pin-1',
              latitude: 49.01,
              longitude: 8.40,
              creationDate: DateTime.utc(2026, 12, 22, 12, 5, 0),
              title: 'Saved offline',
              creator: 'alice',
              groupId: 'group-0',
              keepAlive: true,
              onlySession: false,
              ttl: DateTime.utc(2026, 12, 22, 12, 5, 0),
            ),
            Uint8List.fromList([1, 2, 3, 4]),
          );
          expect(await pendingRepo.forOwner('alice'), hasLength(1));

          // Internet becomes available again -> automatic sync uploads the pin.
          connectivity.setOnline(true);
          for (
            var i = 0;
            i < 100 && pinsApi.createdIdempotencyKeys.isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          for (
            var i = 0;
            i < 100 && (await pendingRepo.forOwner('alice')).isNotEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }

          expect(pinsApi.createdIdempotencyKeys, ['offline-pin-1']);
          expect(await pendingRepo.forOwner('alice'), isEmpty);
          expect(bootstrapCalls, greaterThanOrEqualTo(2));
        } finally {
          await tester.pumpWidget(const SizedBox());
          container.dispose();
          await db.close();
        }
      });
    },
  );
}
