import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/entity/pin_like_entity.dart';
import 'package:buff_lisa/data/entity/user_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/geo_json_repository.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/repository/pin_photo_history_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/repository/user_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/geojson_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/batch_read.dart';
import 'support/pin_image_test_cache.dart';

class _FakeBootstrapApi extends BootstrapSyncApi {
  _FakeBootstrapApi(this.handler) : super(ApiClient());

  final Future<BootstrapSyncPayload> Function(DateTime? since) handler;

  @override
  Future<BootstrapSyncPayload> fetch({DateTime? since}) => handler(since);
}

class _CountingUsersApi extends UsersApi {
  int getUserXpCalls = 0;
  int getUserAchievementsCalls = 0;

  @override
  Future<UserXpDto?> getUserXp(String userId) async {
    getUserXpCalls++;
    return UserXpDto(
      totalXp: 500,
      currentLevel: 7,
      currentLevelXp: 50,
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

class _CountingPinDesignsApi extends GroupPinDesignsApi {
  int getCatalogCalls = 0;

  @override
  Future<GroupPinDesignCatalogDto?> getGroupPinDesignCatalog(
    String groupId,
  ) async {
    getCatalogCalls++;
    return GroupPinDesignCatalogDto(revision: 9);
  }
}

class _CountingRankingApi extends RankingApi {
  int mapInfoCalls = 0;
  int groupRankingCalls = 0;
  int userRankingCalls = 0;
  MapInfoDto mapInfoResponse = MapInfoDto(
    id: '1',
    gid0: 'DEU',
    name0: 'Germany',
    gid1: 'DEU.1_1',
    name1: 'Baden',
    gid2: 'DEU.1.1_1',
    name2: 'Karlsruhe',
  );
  List<GroupRankingDtoInner> groupRankingResponse = [
    GroupRankingDtoInner(
      rankNr: 1,
      points: 42,
      groupInfoDto: GroupDto(id: 'group-0', name: 'Crew', visibility: 0),
    ),
  ];
  List<UserRankingDtoInner> userRankingResponse = [
    UserRankingDtoInner(
      rankNr: 2,
      points: 21,
      userInfoDto: UserInfoDto(userId: 'alice', username: 'Alice'),
    ),
  ];

  @override
  Future<List<MapInfoDto>?> getMapInfo({
    num? latitude,
    num? longitude,
  }) async {
    mapInfoCalls++;
    return [mapInfoResponse];
  }

  @override
  Future<List<GroupRankingDtoInner>?> groupRanking({
    String? gid0,
    String? gid1,
    String? gid2,
    DateTime? since,
    bool? season,
    int? page,
    int? size,
  }) async {
    groupRankingCalls++;
    return groupRankingResponse;
  }

  @override
  Future<List<UserRankingDtoInner>?> userRanking({
    String? gid0,
    String? gid1,
    String? gid2,
    DateTime? since,
    bool? season,
    int? page,
    int? size,
  }) async {
    userRankingCalls++;
    return userRankingResponse;
  }
}

BootstrapSyncPayload _payload({
  required DateTime cursor,
  int totalXp = 120,
  int designRevision = 2,
  bool achievementsUnchanged = false,
}) {
  return BootstrapSyncPayload(
    syncCursor: cursor,
    fullSync: false,
    user: UserInfoDto(userId: 'alice', username: 'Alice'),
    userProfileImage: 'https://objects.test/users/alice/full.png',
    userProfileImageSmall: 'https://objects.test/users/alice/small.png',
    userXp: UserXpDto(
      totalXp: totalXp,
      currentLevel: 3,
      currentLevelXp: 20,
      nextLevelXp: 100,
    ),
    userLikeCount: 10,
    achievements: achievementsUnchanged
        ? const []
        : [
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
    achievementsUnchanged: achievementsUnchanged,
    groups: [
      GroupDto(
        id: 'group-0',
        name: 'Group 0',
        visibility: 0,
        pinStyle: GroupDtoPinStyleEnum.aurora,
      ),
    ],
    groupPinDesigns: {
      'group-0': GroupPinDesignCatalogDto(revision: designRevision),
    },
    pins: const [],
    profilePinIds: const [],
    deletedPins: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dotenv.loadFromString(envString: 'API_HOST=http://localhost');
  });

  test(
    'warm startup serves persisted XP, achievements, and pin designs immediately without waiting for bootstrap',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final initialCache = BootstrapSeedCache(
        sharedPreferences: prefs,
        userId: 'alice',
      );
      initialCache.seed(
        _payload(cursor: DateTime.utc(2026, 12, 22, 10)),
      );
      await Future<void>.delayed(Duration.zero);
      initialCache.dispose();

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final usersApi = _CountingUsersApi();
      final pinDesignsApi = _CountingPinDesignsApi();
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
          groupPinDesignsApiProvider.overrideWithValue(pinDesignsApi),
        ],
      );
      addTearDown(container.dispose);

      final syncSub = container.listen(syncingServiceProvider, (_, _) {});
      addTearDown(syncSub.close);
      final xpSub = container.listen(userXpProvider('alice'), (_, _) {});
      addTearDown(xpSub.close);
      final achSub = container.listen(achievementsProvider, (_, _) {});
      addTearDown(achSub.close);
      final designSub = container.listen(
        groupPinDesignCatalogProvider('group-0'),
        (_, _) {},
      );
      addTearDown(designSub.close);

      final syncFuture = container
          .read(syncingServiceProvider.notifier)
          .syncToBackend();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(bootstrapSeedCacheProvider).isBootstrapping, isTrue);

      final xpBeforeBootstrap = await container.read(
        userXpProvider('alice').future,
      );
      final achBeforeBootstrap = await container.read(
        achievementsProvider.future,
      );
      final designBeforeBootstrap = await container.read(
        groupPinDesignCatalogProvider('group-0').future,
      );

      expect(xpBeforeBootstrap?.totalXp, 120);
      expect(achBeforeBootstrap.single.name, 'Creator');
      expect(designBeforeBootstrap?.revision, 2);
      expect(usersApi.getUserXpCalls, 0);
      expect(usersApi.getUserAchievementsCalls, 0);
      expect(pinDesignsApi.getCatalogCalls, 0);

      gate.complete(
        _payload(
          cursor: DateTime.utc(2026, 12, 22, 11),
          totalXp: 180,
          designRevision: 3,
          achievementsUnchanged: true,
        ),
      );
      await syncFuture;

      final updatedXp = await container.read(userXpProvider('alice').future);
      final updatedDesign = await container.read(
        groupPinDesignCatalogProvider('group-0').future,
      );
      expect(updatedXp?.totalXp, 180);
      expect(updatedDesign?.revision, 3);
      expect(usersApi.getUserXpCalls, 0);
      expect(pinDesignsApi.getCatalogCalls, 0);

      container.invalidate(userXpProvider('alice'));
      final networkXp = await container.read(userXpProvider('alice').future);
      expect(usersApi.getUserXpCalls, 1);
      expect(networkXp?.totalXp, 500);
    },
  );

  test(
    'DistrictService and rankings restore persisted local cache on restart and skip redundant requests',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final rankingApi = _CountingRankingApi();

      ProviderContainer makeContainer() => ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          globalDataOnceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'alice',
              refreshToken: 'alice-refresh',
              cameras: [],
            ),
          ),
          rankingApiProvider.overrideWithValue(rankingApi),
        ],
      );

      final first = makeContainer();
      first.read(mapZoomLevelProvider.notifier).setZoom(14);
      first.read(districtServiceProvider.notifier).updateLatLong(49.01, 8.40, 14);
      await first.read(districtServiceProvider.notifier).refetch();
      expect(rankingApi.mapInfoCalls, 1);
      expect(first.read(districtServiceProvider)?.name2, 'Karlsruhe');

      final firstGroupRankings = await first.read(
        groupRankingProvider('DEU.1.1_1').future,
      );
      final firstUserRankings = await first.read(
        userRankingProvider('DEU.1.1_1').future,
      );
      expect(firstGroupRankings?.single.points, 42);
      expect(firstUserRankings?.single.points, 21);
      expect(rankingApi.groupRankingCalls, 1);
      expect(rankingApi.userRankingCalls, 1);
      await Future<void>.delayed(Duration.zero);
      first.dispose();

      final second = makeContainer();
      addTearDown(second.dispose);
      second.read(mapZoomLevelProvider.notifier).setZoom(14);
      expect(second.read(districtServiceProvider)?.name2, 'Karlsruhe');

      second.read(districtServiceProvider.notifier).updateLatLong(49.01, 8.40, 14);
      await second.read(districtServiceProvider.notifier).refetch();
      expect(rankingApi.mapInfoCalls, 1);

      final cachedGroups = await second.read(
        groupRankingProvider('DEU.1.1_1').future,
      );
      final cachedUsers = await second.read(
        userRankingProvider('DEU.1.1_1').future,
      );
      expect(cachedGroups?.single.points, 42);
      expect(cachedUsers?.single.points, 21);
      expect(rankingApi.groupRankingCalls, 1);
      expect(rankingApi.userRankingCalls, 1);

      final rawMap =
          jsonDecode(prefs.getString(GlobalDataRepository.cachedRankingsKey)!)
              as Map<String, dynamic>;
      (rawMap['group:2:DEU.1.1_1'] as Map<String, dynamic>)['fetchedAtMs'] =
          DateTime.now()
              .toUtc()
              .subtract(const Duration(minutes: 10))
              .millisecondsSinceEpoch;
      await prefs.setString(
        GlobalDataRepository.cachedRankingsKey,
        jsonEncode(rawMap),
      );
      rankingApi.groupRankingResponse = [
        GroupRankingDtoInner(
          rankNr: 1,
          points: 99,
          groupInfoDto: GroupDto(id: 'group-0', name: 'Crew', visibility: 0),
        ),
      ];

      final staleSub = second.listen(
        groupRankingProvider('DEU.1.1_1'),
        (_, _) {},
      );
      addTearDown(staleSub.close);
      second.invalidate(groupRankingProvider('DEU.1.1_1'));
      final immediateStale = await second.read(
        groupRankingProvider('DEU.1.1_1').future,
      );
      expect(immediateStale?.single.points, 42);

      for (var i = 0; i < 20 && rankingApi.groupRankingCalls < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(rankingApi.groupRankingCalls, 2);
      final refreshed = await second.read(
        groupRankingProvider('DEU.1.1_1').future,
      );
      expect(refreshed?.single.points, 99);
    },
  );

  test(
    'cached pin likes and other users survive restart and LikeService refreshes stale entries in background',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final firstLikes = PinLikeRepository(
        db,
        maxItems: 500,
        ttlDuration: const Duration(days: 7),
      );
      final firstUsers = UserRepository(db);
      await firstLikes.put(
        PinLikeEntity(
          id: 'pin-1',
          likeCount: 5,
          hasLike: true,
          ttl: DateTime.now().subtract(const Duration(minutes: 10)),
        ),
      );
      await firstUsers.put(
        UserEntity.fromDto(
          UserInfoDto(userId: 'bob', username: 'Bob'),
          false,
        ),
      );
      firstLikes.dispose();

      final restartedLikes = PinLikeRepository(
        db,
        maxItems: 500,
        ttlDuration: const Duration(days: 7),
      );
      addTearDown(restartedLikes.dispose);
      final restartedUsers = UserRepository(db);
      await Future.wait([restartedLikes.ready, restartedUsers.ready]);

      expect((await restartedLikes.get('pin-1'))?.likeCount, 5);
      expect((await restartedUsers.get('bob'))?.username, 'Bob');

      var batchCalls = 0;
      final coalescer = BatchReadCoalescer(
        window: Duration.zero,
        read: (items) async {
          batchCalls++;
          return [
            for (final item in items)
              BatchReadResult(
                kind: batchResultKind(item.kind),
                id: item.id,
                status: 200,
                likes: PinLikeDto(likeCount: 8, likedByUser: true),
              ),
          ];
        },
      );
      addTearDown(coalescer.dispose);

      final container = ProviderContainer(
        overrides: [
          pinLikeRepositoryProvider.overrideWithValue(restartedLikes),
          batchReadCoalescerProvider.overrideWithValue(coalescer),
          likeApiProvider.overrideWithValue(LikesApi(ApiClient())),
          globalDataOnceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'alice',
              refreshToken: 'alice-refresh',
              cameras: [],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(likeServiceProvider('pin-1'), (_, _) {});
      addTearDown(sub.close);
      final initial = await container.read(likeServiceProvider('pin-1').future);
      expect(initial.likeCount, 5);

      for (var i = 0; i < 20 && batchCalls < 1; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(batchCalls, 1);
      expect(container.read(likeServiceProvider('pin-1')).value?.likeCount, 8);
    },
  );

  test(
    'persisted object URL index resolves disk-cached images after restart with zero API calls',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final firstRegistry = SuppliedImageUrlRegistry(
        sharedPreferences: prefs,
        userId: 'alice',
        persistDebounce: Duration.zero,
      );
      firstRegistry.register(
        BatchReadKind.pinImageThumbnail,
        'pin-1',
        'https://storage.test/pins/pin-1.thumb.jpg?X-Amz-Date=20240101T000000Z&X-Amz-Expires=900&X-Amz-Signature=expired',
      );
      firstRegistry.register(
        BatchReadKind.userImageSmall,
        'alice',
        'https://storage.test/users/alice/small.jpg?X-Amz-Date=20240101T000000Z&X-Amz-Expires=900&X-Amz-Signature=expired',
      );
      firstRegistry.dispose();
      await Future<void>.delayed(Duration.zero);

      final restartedRegistry = SuppliedImageUrlRegistry(
        sharedPreferences: prefs,
        userId: 'alice',
      );
      addTearDown(restartedRegistry.dispose);
      expect(
        restartedRegistry.lookup(BatchReadKind.pinImageThumbnail, 'pin-1'),
        isNull,
      );
      expect(
        restartedRegistry.lookupObjectUrl(
          BatchReadKind.pinImageThumbnail,
          'pin-1',
        ),
        'https://storage.test/pins/pin-1.thumb.jpg',
      );

      var renewCalls = 0;
      var batchCalls = 0;
      final cachedKeys = <String>{
        'session:https://storage.test/pins/pin-1.thumb.jpg?#',
        'session:https://storage.test/users/alice/small.jpg?#::',
      };
      final batch = BatchReadCoalescer(
        window: Duration.zero,
        read: (items) async {
          batchCalls++;
          return [
            for (final item in items)
              BatchReadResult(
                kind: batchResultKind(item.kind),
                id: item.id,
                status: 200,
                imageUrl: 'https://storage.test/fresh/${item.id}',
              ),
          ];
        },
      );
      addTearDown(batch.dispose);

      final sources = RemoteImageSources(
        registry: restartedRegistry,
        batch: batch,
        namespace: 'session',
        hasCachedFile: (cacheKey) async => cachedKeys.contains(cacheKey),
        renewPhoto: (id) async {
          renewCalls++;
          return PinPhotoDto(
            id: id,
            pinId: id,
            contributorUsername: 'alice',
            observedAt: DateTime.utc(2026),
            isOriginal: true,
            image: 'https://storage.test/fresh/$id.jpg',
            imageThumbnail: 'https://storage.test/fresh/$id.thumb.jpg',
          );
        },
      );

      final cachedPin = await sources.resolve(
        const RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin-1'),
        attempt: 0,
      );
      final cachedAvatar = await sources.resolve(
        const RemoteImageReference(kind: RemoteImageKind.user, id: 'alice'),
        attempt: 0,
      );
      expect(
        cachedPin?.cacheKey,
        'session:https://storage.test/pins/pin-1.thumb.jpg?#',
      );
      expect(
        cachedAvatar?.cacheKey,
        'session:https://storage.test/users/alice/small.jpg?#::',
      );
      expect(renewCalls, 0);
      expect(batchCalls, 0);

      final secondPin = sources.resolve(
        const RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin-1'),
        attempt: 0,
      );
      expect(secondPin, isA<RemoteImageSource>());

      cachedKeys.clear();
      final uncachedFull = await sources.resolve(
        const RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin-1'),
        attempt: 1,
      );
      expect(uncachedFull?.url, 'https://storage.test/fresh/pin-1.jpg');
      expect(renewCalls, 1);
    },
  );

  test(
    'PhotoLibrary persists verified pin histories across restarts and invalidates on pin update',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final pins = PinRepository(db);
      final histories = PinPhotoHistoryRepository(db);
      addTearDown(histories.dispose);

      await pins.put(
        PinEntity(
          pinId: 'pin-1',
          latitude: 49,
          longitude: 8,
          creationDate: DateTime.utc(2026),
          creator: 'alice',
          groupId: 'group-0',
          lastSynced: DateTime.utc(2026),
          ttl: DateTime.utc(2026),
          onlySession: false,
        ),
      );

      var historyFetches = 0;
      PhotoLibrary makeLibrary() => PhotoLibrary(
        histories: histories,
        pins: pins,
        sharedPreferences: prefs,
        userId: 'alice',
        fetchPage: (_, _) async => const GalleryPhotoPage(items: []),
        fetchHistory: (id) async {
          historyFetches++;
          return [
            PinPhotoDto(
              id: id,
              pinId: id,
              contributorId: 'alice',
              contributorUsername: 'Alice',
              observedAt: DateTime.utc(2026),
              isOriginal: true,
              image: 'https://storage.test/pins/$id.jpg',
            ),
          ];
        },
        resolvePhotos: (_) async => {},
        publish: (_, _) {},
        publishRenewed: (_, _) {},
      );

      final first = makeLibrary();
      await first.refreshHistory('pin-1');
      expect(historyFetches, 1);
      first.dispose();
      await Future<void>.delayed(Duration.zero);

      final restarted = makeLibrary();
      addTearDown(restarted.dispose);
      final events = <List<PinPhotoDto>>[];
      final sub = restarted.watchHistory('pin-1').listen(events.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(historyFetches, 1);
      expect(events, isNotEmpty);
      expect(events.last.single.id, 'pin-1');

      await restarted.ingestOriginals([
        PinWithOptionalImageDto(
          id: 'pin-1',
          latitude: 49,
          longitude: 8,
          creationDate: DateTime.utc(2026),
          creationUser: 'alice',
          groupId: 'group-0',
        ),
      ]);
      for (var i = 0; i < 20 && historyFetches < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(historyFetches, 2);
    },
  );

  testWidgets(
    'RemoteImage previewThenFull renders decoded full image immediately without preview stage on remount',
    (tester) async {
      PaintingBinding.instance.imageCache.clear();
      final cache = PinImageTestCache()..install();
      addTearDown(cache.dispose);
      final sources = createTestImageSources();

      var shown = true;
      Widget view() => ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(sources)],
        child: MaterialApp(
          home: Center(
            child: SizedBox(
              width: 200,
              height: 300,
              child: shown
                  ? const RemoteImage(
                      image: RemoteImageReference(
                        kind: RemoteImageKind.pin,
                        id: 'pin',
                        photoId: 'photo',
                        thumbnailUrl: 'https://test/thumb',
                        imageUrl: 'https://test/full',
                      ),
                      policy: RemoteImagePolicy.previewThenFull,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );

      await tester.pumpWidget(view());
      await pumpImageLoads(tester);
      expect(find.byType(RawImage), findsOneWidget);

      shown = false;
      await tester.pumpWidget(view());
      await tester.pump();

      shown = true;
      await tester.pumpWidget(view());
      final thumbImages = find.byWidgetPredicate(
        (widget) =>
            widget is CachedNetworkImage && widget.imageUrl.endsWith('/thumb'),
      );
      final fullImages = find.byWidgetPredicate(
        (widget) =>
            widget is CachedNetworkImage && widget.imageUrl.endsWith('/full'),
      );
      expect(thumbImages, findsNothing);
      expect(fullImages, findsOneWidget);
      final opacityLayer = tester.renderObject<RenderAnimatedOpacity>(
        find.ancestor(of: fullImages, matching: find.byType(AnimatedOpacity)),
      );
      expect(opacityLayer.opacity.value, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 11));
    },
  );

  test(
    'PhotoLibrary never fetches or deletes remote history for unsynced draft pins',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final pins = PinRepository(db);
      final histories = PinPhotoHistoryRepository(db);
      addTearDown(histories.dispose);

      var historyFetches = 0;
      final library = PhotoLibrary(
        histories: histories,
        pins: pins,
        userId: 'alice',
        fetchPage: (_, _) async => const GalleryPhotoPage(items: []),
        fetchHistory: (_) async {
          historyFetches++;
          throw ApiException(403, 'Forbidden');
        },
        resolvePhotos: (_) async => const {},
        publish: (_, _) {},
        publishRenewed: (_, _) {},
      );
      addTearDown(library.dispose);

      final writeStarted = library.beginWrite();
      final draft = PinEntity(
        pinId: 'local-draft-1',
        latitude: 48.13,
        longitude: 11.57,
        creationDate: DateTime.utc(2026, 12, 22, 10),
        creator: 'alice',
        groupId: 'group-1',
        title: 'Local draft',
        keepAlive: true,
        onlySession: false,
        ttl: DateTime.utc(2026, 12, 22, 10),
      );
      await library.accept(
        draft,
        PinPhotoDto(
          id: draft.pinId,
          pinId: draft.pinId,
          contributorId: draft.creator,
          contributorUsername: 'alice',
          observedAt: draft.creationDate,
          isOriginal: true,
        ),
        startedAt: writeStarted,
      );

      final sub = library.watchHistory(draft.pinId).listen((_) {});
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await library.refreshHistory(draft.pinId);

      expect(historyFetches, 0);
      expect(library.canWrite(draft, writeStarted), isTrue);
      expect(await pins.get(draft.pinId), isNotNull);
    },
  );

  test('GlobalDataRepository.resetSyncState clears all persisted startup caches', () async {
    SharedPreferences.setMockInitialValues({
      GlobalDataRepository.lastSeenKey: 123,
      '${GlobalDataRepository.bootstrapAchievementsPrefix}alice': '[]',
      '${GlobalDataRepository.bootstrapUserXpPrefix}alice': '{}',
      '${GlobalDataRepository.bootstrapPinDesignsPrefix}alice': '{}',
      GlobalDataRepository.cachedMapInfoKey: '{}',
      GlobalDataRepository.cachedRankingsKey: '{}',
      '${GlobalDataRepository.suppliedImageUrlsPrefix}alice': '{}',
      '${GlobalDataRepository.photoHistoryVerifiedPrefix}alice': ['pin-1'],
      GlobalDataRepository.themeKey: 'dark',
    });
    final prefs = await SharedPreferences.getInstance();

    await GlobalDataRepository.resetSyncState(prefs);

    expect(prefs.getKeys(), {GlobalDataRepository.themeKey});
  });
}
