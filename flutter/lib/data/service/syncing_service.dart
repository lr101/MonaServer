import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/entity/user_entity.dart';
import 'package:buff_lisa/data/entity/user_like_entity.dart';
import 'package:buff_lisa/data/entity/user_pins_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/repository/group_repository.dart';
import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/repository/pending_pin_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/repository/user_pins_repository.dart';
import 'package:buff_lisa/data/repository/user_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/like_service.dart';
import 'package:buff_lisa/data/service/pending_pin_uploader.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/progression/data/group_achievement_provider.dart';
import 'package:buff_lisa/features/progression/data/group_xp_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/util/core/cache_impl.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'syncing_service.g.dart';

enum SyncState { init, syncing, finished, failed }

Set<String> removedUserGroupIds(
  Iterable<String> localGroupIds,
  SyncDto response,
) {
  final remoteGroupIds = response.groupUpdates
      .map((groupUpdate) => groupUpdate.group.id)
      .toSet();
  return removedUserGroupIdsFromRemote(localGroupIds, remoteGroupIds);
}

Set<String> removedUserGroupIdsFromRemote(
  Iterable<String> localGroupIds,
  Set<String> remoteGroupIds,
) {
  final removed = localGroupIds.toSet();
  removed.removeWhere(remoteGroupIds.contains);
  return removed;
}

final initialSyncCompleteProvider = Provider<bool>(
  (ref) =>
      ref.watch(lastSeenProvider(GlobalDataRepository.lastSeenKey)) != null,
);

@riverpod
class SyncingService extends _$SyncingService {
  late PinsApi _pinsApi;
  late IGroupRepository _groupRepository;
  late IPinRepository _pinRepository;
  bool _lastRunFailed = false;

  @override
  SyncState build() {
    _pinsApi = ref.watch(pinApiProvider);
    _groupRepository = ref.watch(groupRepositoryProvider);
    _pinRepository = ref.watch(pinRepositoryProvider);
    return SyncState.init;
  }

  Future<void> syncToBackend({bool Function()? isActive}) async {
    final owner = ref;
    final accountIsCurrent = accountOperation(owner);
    bool isCurrent() =>
        owner.mounted && accountIsCurrent() && (isActive?.call() ?? true);
    if (!isCurrent()) return;
    state = SyncState.syncing;
    const key = GlobalDataRepository.lastSeenKey;
    final startedAt = DateTime.now().toUtc();
    final seedCache = ref.read(bootstrapSeedCacheProvider);
    final bootstrapApi = ref.read(bootstrapSyncApiProvider);
    try {
      final localGroups = await _groupRepository.watchUserGroups().first;
      if (!isCurrent()) return;
      final lastSeen = localGroups.isEmpty
          ? null
          : ref.read(lastSeenProvider(key));
      Object? firstError;
      StackTrace? firstStackTrace;
      Set<String> deletedPinIds = const {};
      DateTime? serverCursor;
      var usedBootstrap = false;
      var pulled = false;

      if (bootstrapApi != null) {
        seedCache.beginBootstrap();
        try {
          serverCursor = await _syncFromBootstrap(
            bootstrapApi,
            seedCache,
            localGroups,
            lastSeen,
            isCurrent,
          );
          usedBootstrap = serverCursor != null;
          pulled = usedBootstrap;
          if (!usedBootstrap) {
            seedCache.finishBootstrap(succeeded: false);
          }
        } catch (error, stackTrace) {
          seedCache.finishBootstrap(succeeded: false);
          if (_isBootstrapEndpointUnsupported(error)) {
            usedBootstrap = false;
          } else {
            firstError = error;
            firstStackTrace = stackTrace;
            usedBootstrap = true;
          }
        }
      }

      if (!isCurrent()) return;

      if (!usedBootstrap) {
        try {
          deletedPinIds = await _syncFromBackend(lastSeen, isCurrent);
          pulled = true;
        } catch (error, stackTrace) {
          firstError = error;
          firstStackTrace = stackTrace;
        }
      }
      if (!isCurrent()) return;
      if (!usedBootstrap) {
        try {
          await _syncCurrentUser(isCurrent);
        } catch (error, stackTrace) {
          firstError ??= error;
          firstStackTrace ??= stackTrace;
        }
      }
      if (!isCurrent()) return;
      try {
        await _syncOfflinePins(isCurrent);
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
      if (!isCurrent()) return;
      if (!usedBootstrap && pulled) {
        try {
          await _syncCurrentUserProfile(deletedPinIds, isCurrent);
        } catch (error, stackTrace) {
          firstError ??= error;
          firstStackTrace ??= stackTrace;
        }
      }
      if (!isCurrent()) return;
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStackTrace!);
      }
      ref
          .read(lastSeenProvider(key).notifier)
          .setLastSeen(serverCursor ?? startedAt);
      state = SyncState.finished;
      if (_lastRunFailed) {
        _lastRunFailed = false;
        final userId = ref.read(userIdProvider);
        ref.invalidate(userXpProvider(userId));
        ref.invalidate(userLikeServiceProvider(userId));
        ref.invalidate(achievementsProvider);
      }
      ref.read(remoteImageRetrySignalProvider.notifier).trigger();
    } catch (e) {
      if (!isCurrent()) return;
      _lastRunFailed = true;
      state = SyncState.failed;
      rethrow;
    }
  }

  Future<void> _syncCurrentUser(bool Function() isCurrent) async {
    final userId = ref.read(userIdProvider);
    if (userId.isEmpty) return;
    final users = ref.read(userRepositoryProvider);
    final userApi = ref.read(userApiProvider);
    final before = await users.get(userId);
    if (!isCurrent()) return;
    final user = await userApi.getUser(userId);
    if (!isCurrent()) return;
    if (user == null) throw StateError('User sync returned no response');
    final latest = await users.get(userId);
    if (!isCurrent()) return;
    if (latest != null &&
        (before == null || !before.hasSameDetailsAs(latest))) {
      return;
    }
    await users.put(UserEntity.fromDto(user, false, keepAlive: true));
  }

  static bool _isBootstrapEndpointUnsupported(Object error) =>
      error is ApiException &&
      (error.code == 404 || error.code == 405 || error.code == 501);

  Future<DateTime?> _syncFromBootstrap(
    BootstrapSyncApi bootstrapApi,
    BootstrapSeedCache seedCache,
    List<GroupEntity> localUserGroups,
    DateTime? lastSeen,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return null;
    final groupRepository = _groupRepository;
    final pinRepository = _pinRepository;
    final userRepository = ref.read(userRepositoryProvider);
    final userLikeRepository = ref.read(userLikeRepositoryProvider);
    final userPinsRepository = ref.read(userPinsRepositoryProvider);
    final db = ref.read(accountDatabaseProvider);

    final currentUserId = ref.read(userIdProvider);
    final effectiveSince = localUserGroups.isEmpty ? null : lastSeen;
    final beforeUserFuture = currentUserId.isEmpty
        ? Future<UserEntity?>.value()
        : userRepository.get(currentUserId);
    final payload = await bootstrapApi.fetch(since: effectiveSince);
    final beforeUser = await beforeUserFuture;
    if (!isCurrent()) return null;

    final userId = payload.user.userId;
    final localGroupsById = <String, GroupEntity>{
      for (final group in localUserGroups) group.groupId: group,
    };
    final remoteGroupIds = payload.groups.map((group) => group.id).toSet();
    final removedGroupIds = removedUserGroupIdsFromRemote(
      localGroupsById.keys,
      remoteGroupIds,
    ).toList(growable: false);

    final registry = ref.read(suppliedImageUrlRegistryProvider);
    if (payload.userProfileImage case final url? when url.isNotEmpty) {
      registry.register(BatchReadKind.userImage, userId, url);
    }
    if (payload.userProfileImageSmall case final url? when url.isNotEmpty) {
      registry.register(BatchReadKind.userImageSmall, userId, url);
    }
    for (final groupDto in payload.groups) {
      registerGroupImageUrls(ref, groupDto);
    }

    final affectedGroups = <String>{};
    if (payload.deletedPins.isNotEmpty) {
      final deletedEntities = await _getPinsInChunks(
        pinRepository,
        payload.deletedPins,
      );
      if (!isCurrent()) return null;
      for (final pin in deletedEntities) {
        affectedGroups.add(pin.groupId);
      }
    }

    final changedAchievementGroupIds = <String>{...affectedGroups};
    final groupsToUpsert = <GroupEntity>[];
    for (final groupDto in payload.groups) {
      final existingGroup = localGroupsById[groupDto.id];
      final syncedPinStyle = groupDto.pinStyle?.value ?? 'classic';
      final achievementStateChanged =
          existingGroup == null ||
          existingGroup.pinStyle != syncedPinStyle ||
          (groupDto.lastUpdated != null &&
              groupDto.lastUpdated != existingGroup.lastUpdated);
      if (achievementStateChanged) {
        changedAchievementGroupIds.add(groupDto.id);
      }
      groupsToUpsert.add(
        GroupEntity.fromGroupDto(
          groupDto,
          false,
          true,
          keepAlive: true,
          isActivated: existingGroup?.isActivated ?? true,
        ),
      );
    }

    final profilePinIdSet = payload.profilePinIds.toSet();
    final pinsToUpsert = payload.pins
        .map(
          (pin) => PinEntity.fromDto(
            pin,
            false,
            keepAlive: profilePinIdSet.contains(pin.id),
          ),
        )
        .toList(growable: false);
    final updatedPinGroupIds = <String>{};
    final updatedCreatorIds = <String>{};
    for (final pin in payload.pins) {
      registerPinImageUrl(ref, pin);
      updatedPinGroupIds.add(pin.groupId);
      updatedCreatorIds.add(pin.creationUser);
    }

    final currentUserEntity = UserEntity.fromDto(
      payload.user,
      false,
      keepAlive: true,
    );
    final currentUserLikesEntity = UserLikeEntity.fromDto(
      UserLikesDto(likeCount: payload.userLikeCount),
      userId,
      false,
    );
    final userPinsEntity = UserPinsEntity(
      userId: userId,
      pins: payload.profilePinIds,
      keepAlive: true,
      ttl: payload.syncCursor,
      onlySession: false,
    );

    await Future.wait([
      if (groupRepository case final CacheImpl cache) cache.ready,
      if (pinRepository case final CacheImpl cache) cache.ready,
      if (userRepository case final CacheImpl cache) cache.ready,
      if (userLikeRepository case final CacheImpl cache) cache.ready,
      if (userPinsRepository case final CacheImpl cache) cache.ready,
    ]);
    if (!isCurrent()) return null;

    await db.transaction(() async {
      if (removedGroupIds.isNotEmpty) {
        await groupRepository.deleteMultiple(removedGroupIds);
        for (final groupId in removedGroupIds) {
          await pinRepository.updateKeepAlive(groupId, false, true);
        }
      }
      if (payload.deletedPins.isNotEmpty) {
        await pinRepository.deleteMultiple(payload.deletedPins);
      }
      if (groupsToUpsert.isNotEmpty) {
        await groupRepository.putMultiple(groupsToUpsert);
      }
      if (pinsToUpsert.isNotEmpty) {
        await pinRepository.putMultiple(pinsToUpsert);
      }
      final latestUser = await userRepository.get(userId);
      final userEditedDuringRequest =
          latestUser != null &&
          (beforeUser == null || !beforeUser.hasSameDetailsAs(latestUser));
      if (!userEditedDuringRequest) {
        await userRepository.put(currentUserEntity);
      }
      await userLikeRepository.put(currentUserLikesEntity);
      await userPinsRepository.put(userPinsEntity);
    });
    if (!isCurrent()) return null;

    final hadUserXpValueBeforeSeed =
        ref.read(userXpProvider(userId).exists) &&
        ref.read(userXpProvider(userId)).hasValue;
    final hadAchievementsValueBeforeSeed =
        ref.read(achievementsProvider.exists) &&
        ref.read(achievementsProvider).hasValue;

    final seedChanges = seedCache.seed(payload);
    seedCache.finishBootstrap(succeeded: true);

    if (ref.read(photoLibraryProvider.exists)) {
      final photoLibrary = ref.read(photoLibraryProvider);
      for (final groupId in removedGroupIds) {
        if (!isCurrent()) return null;
        await photoLibrary.removeGroup(groupId);
      }
      if (payload.deletedPins.isNotEmpty && isCurrent()) {
        await photoLibrary.removePins(payload.deletedPins);
      }
      if (payload.pins.isNotEmpty && isCurrent()) {
        await photoLibrary.ingestOriginals(payload.pins);
      }
      if (!isCurrent()) return null;
      for (final groupId in removedGroupIds) {
        unawaited(photoLibrary.reloadAfterLeaving(groupId));
      }
    } else if (isCurrent()) {
      final photoLibrary = ref.read(photoLibraryProvider);
      if (payload.pins.isNotEmpty) {
        unawaited(
          photoLibrary.ingestOriginals(payload.pins).catchError((
            Object error,
            StackTrace stack,
          ) {
            reportFailure(FailureSite.photoCache, error, stack);
          }),
        );
      } else {
        unawaited(
          photoLibrary.hydrate().catchError((Object error, StackTrace stack) {
            reportFailure(FailureSite.photoCache, error, stack);
          }),
        );
      }
    }

    if (hadUserXpValueBeforeSeed) {
      if (seedChanges.userXpChanged) {
        ref.invalidate(userXpProvider(userId));
      } else {
        seedCache.consumeUserXp(userId);
      }
    }
    if (hadAchievementsValueBeforeSeed) {
      if (!payload.achievementsUnchanged) {
        ref.invalidate(achievementsProvider);
      } else {
        seedCache.consumeAchievements(userId);
      }
    }
    for (final group in payload.groups) {
      final groupId = group.id;
      final hasDesignValue =
          ref.read(groupPinDesignCatalogProvider(groupId).exists) &&
          ref.read(groupPinDesignCatalogProvider(groupId)).hasValue;
      if (!hasDesignValue) continue;
      if (seedChanges.changedPinDesignGroupIds.contains(groupId)) {
        ref.invalidate(groupPinDesignCatalogProvider(groupId));
      } else {
        seedCache.consumeGroupPinDesignCatalog(groupId);
      }
    }
    for (final creatorId in updatedCreatorIds) {
      if (creatorId != userId) {
        ref.invalidate(userXpProvider(creatorId));
      }
    }
    for (final groupId in updatedPinGroupIds) {
      ref.invalidate(groupProgressionProvider(groupId));
      changedAchievementGroupIds.add(groupId);
    }
    for (final groupId in changedAchievementGroupIds) {
      ref.invalidate(groupAchievementsProvider(groupId));
    }

    return payload.syncCursor;
  }

  Future<List<PinEntity>> _getPinsInChunks(
    IPinRepository pinRepository,
    List<String> pinIds,
  ) async {
    const batchSize = 500;
    final found = <PinEntity>[];
    for (var start = 0; start < pinIds.length; start += batchSize) {
      final chunk = pinIds.skip(start).take(batchSize).toList(growable: false);
      found.addAll((await pinRepository.getList(chunk)).whereType<PinEntity>());
    }
    return found;
  }

  Future<Set<String>> _syncFromBackend(
    DateTime? lastSeen,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return const {};
    final groupRepository = _groupRepository;
    final pinRepository = _pinRepository;
    final db = ref.read(accountDatabaseProvider);
    final response = await _pinsApi.callSync(lastSeen: lastSeen);
    if (!isCurrent()) return const {};
    if (response == null) {
      throw Exception("no sync possible");
    }

    final localUserGroups = await groupRepository.watchUserGroups().first;
    if (!isCurrent()) return const {};
    final localGroupsById = <String, GroupEntity>{
      for (final group in localUserGroups) group.groupId: group,
    };
    final removedGroupIds = removedUserGroupIds(
      localGroupsById.keys,
      response,
    ).toList(growable: false);

    for (final groupId in removedGroupIds) {
      if (!isCurrent()) return const {};
      await ref.read(photoLibraryProvider).removeGroup(groupId);
    }

    final affectedGroups = <String>{};
    if (response.deletedPins.isNotEmpty) {
      final deletedEntities = await _getPinsInChunks(
        pinRepository,
        response.deletedPins,
      );
      if (!isCurrent()) return const {};
      for (final deletedPin in deletedEntities) {
        affectedGroups.add(deletedPin.groupId);
      }
    }

    final groupsToUpsert = <GroupEntity>[];
    final allPinsAdded = <PinWithOptionalImageDto>[];
    final pinsToUpsert = <PinEntity>[];
    final changedAchievementGroupIds = <String>{...affectedGroups};
    final changedProgressionGroupIds = <String>{};
    final changedCreatorIds = <String>{};

    for (final groupUpdate in response.groupUpdates) {
      final groupDto = groupUpdate.group;
      registerGroupImageUrls(ref, groupDto);
      final existingGroup = localGroupsById[groupDto.id];
      final syncedPinStyle = groupDto.pinStyle?.value ?? 'classic';
      final achievementStateChanged =
          existingGroup == null ||
          existingGroup.pinStyle != syncedPinStyle ||
          (groupDto.lastUpdated != null &&
              groupDto.lastUpdated != existingGroup.lastUpdated);
      if (achievementStateChanged) {
        changedAchievementGroupIds.add(groupDto.id);
      }
      groupsToUpsert.add(
        GroupEntity.fromGroupDto(
          groupDto,
          false,
          true,
          keepAlive: true,
          isActivated: existingGroup?.isActivated ?? true,
        ),
      );
      if (groupUpdate.pinsAdded.isNotEmpty) {
        for (final pin in groupUpdate.pinsAdded) {
          registerPinImageUrl(ref, pin);
          allPinsAdded.add(pin);
          pinsToUpsert.add(PinEntity.fromDto(pin, false));
          changedCreatorIds.add(pin.creationUser);
        }
        changedProgressionGroupIds.add(groupDto.id);
        changedAchievementGroupIds.add(groupDto.id);
      }
    }

    if (!isCurrent()) return const {};
    await db.transaction(() async {
      if (removedGroupIds.isNotEmpty) {
        await groupRepository.deleteMultiple(removedGroupIds);
        for (final groupId in removedGroupIds) {
          await pinRepository.updateKeepAlive(groupId, false, true);
        }
      }
      if (response.deletedPins.isNotEmpty) {
        await pinRepository.deleteMultiple(response.deletedPins);
      }
      if (groupsToUpsert.isNotEmpty) {
        await groupRepository.putMultiple(groupsToUpsert);
      }
      if (pinsToUpsert.isNotEmpty) {
        await pinRepository.putMultiple(pinsToUpsert);
      }
    });
    if (!isCurrent()) return const {};
    for (final groupId in removedGroupIds) {
      unawaited(ref.read(photoLibraryProvider).reloadAfterLeaving(groupId));
    }

    if (response.deletedPins.isNotEmpty) {
      await ref.read(photoLibraryProvider).removePins(response.deletedPins);
      if (!isCurrent()) return const {};
    }
    if (allPinsAdded.isNotEmpty) {
      await ref.read(photoLibraryProvider).ingestOriginals(allPinsAdded);
      if (!isCurrent()) return const {};
      for (final groupId in changedProgressionGroupIds) {
        if (!isCurrent()) return const {};
        await ref
            .read(photoLibraryProvider)
            .refreshGallery(PhotoScope(groupId: groupId));
      }
    }

    for (final creatorId in changedCreatorIds) {
      ref.invalidate(userXpProvider(creatorId));
    }
    for (final groupId in changedProgressionGroupIds) {
      ref.invalidate(groupProgressionProvider(groupId));
    }
    for (final groupId in changedAchievementGroupIds) {
      ref.invalidate(groupAchievementsProvider(groupId));
    }
    for (final groupUpdate in response.groupUpdates) {
      registerGroupImageUrls(ref, groupUpdate.group);
    }
    return response.deletedPins.toSet();
  }

  Future<void> _syncCurrentUserProfile(
    Set<String> deletedPinIds,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return;
    final userId = ref.read(userIdProvider);
    if (userId.isEmpty) return;

    final profileRepository = ref.read(userPinsRepositoryProvider);
    final photoLibrary = ref.read(photoLibraryProvider);
    final existingProfile = await profileRepository.get(userId);
    if (!isCurrent()) return;
    final cachedProfilePins = existingProfile == null
        ? const <PinEntity>[]
        : await _getPinsInChunks(_pinRepository, existingProfile.pins);
    if (!isCurrent()) return;
    final cachedProfilePinIds = cachedProfilePins
        .map((pin) => pin.pinId)
        .toSet();
    final hasMissingProfilePins =
        existingProfile != null &&
        existingProfile.pins.any(
          (pinId) => !cachedProfilePinIds.contains(pinId),
        );

    final syncStartedAt = DateTime.now().toUtc();
    final updatedAfter = hasMissingProfilePins ? null : existingProfile?.ttl;
    final profileDeletedPinIds = {...deletedPinIds};
    final profilePinIds = updatedAfter == null
        ? <String>{}
        : (existingProfile?.pins.toSet() ?? <String>{});
    profilePinIds.removeAll(profileDeletedPinIds);

    final changedPins = <String, PinWithOptionalImageDto>{};
    const pageSize = 100;
    DateTime? beforeDate;
    String? beforeId;
    for (var page = 0; ; page++) {
      if (!isCurrent()) return;
      final response = await _pinsApi.getPinImagesByIds(
        userId: userId,
        withImage: false,
        page: page,
        size: pageSize,
        updatedAfter: updatedAfter,
        beforeCreationDate: beforeDate,
        beforeId: beforeId,
      );
      if (!isCurrent()) return;
      if (response == null) {
        throw StateError('Profile pin sync returned no response');
      }
      profileDeletedPinIds.addAll(response.deleted);
      for (final pin in response.items) {
        if (profileDeletedPinIds.contains(pin.id)) continue;
        changedPins[pin.id] = pin;
        profilePinIds.add(pin.id);
      }
      final items = response.items;
      if (items.length < pageSize) break;
      final last = items.last;
      if (beforeDate == last.creationDate && beforeId == last.id) break;
      beforeDate = last.creationDate;
      beforeId = last.id;
    }
    profilePinIds.removeAll(profileDeletedPinIds);

    if (!isCurrent()) return;
    final syncedProfileDtos = changedPins.values
        .where((pin) => !profileDeletedPinIds.contains(pin.id))
        .toList();
    final pinsToCache = syncedProfileDtos
        .map((pin) => PinEntity.fromDto(pin, false, keepAlive: true))
        .toList();
    await _pinRepository.putMultiple(pinsToCache);
    if (!isCurrent()) return;
    final authoredProfileDtos = syncedProfileDtos
        .where((pin) => pin.creationUser == userId)
        .toList();
    if (authoredProfileDtos.isNotEmpty) {
      await photoLibrary.ingestOriginals(authoredProfileDtos);
      if (!isCurrent()) return;
    }
    final additionalDeletedPinIds = profileDeletedPinIds
        .difference(deletedPinIds)
        .toList();
    await _pinRepository.deleteMultiple(additionalDeletedPinIds);
    if (!isCurrent()) return;
    await photoLibrary.removePins(profileDeletedPinIds);
    if (!isCurrent()) return;
    await photoLibrary.refreshGallery(PhotoScope(userId: userId));
    if (!isCurrent()) return;

    await profileRepository.put(
      UserPinsEntity(
        userId: userId,
        pins: profilePinIds.toList(growable: false),
        keepAlive: true,
        ttl: syncStartedAt,
        onlySession: false,
      ),
    );
  }

  Future<void> _syncOfflinePins(bool Function() isCurrent) async {
    if (!isCurrent()) return;
    final pending = ref.read(pendingPinRepositoryProvider);
    final owner = ref.read(userIdProvider);
    final queuedIds = (await pending.forOwner(owner))
        .map((row) => row.pinId)
        .toSet();
    final images = ref.read(pinImageRepositoryProvider);
    final unsyncedPins = _pinRepository is PinRepository
        ? await (_pinRepository as PinRepository).getUnsyncedByCreator(owner)
        : (await _pinRepository.getAll())
              .where((item) => item.lastSynced == null && item.creator == owner)
              .toList(growable: false);
    for (final pin in unsyncedPins) {
      if (!isCurrent()) return;
      if (queuedIds.contains(pin.pinId)) continue;
      final image = await images.fetchImage(pin.pinId, true);
      if (!isCurrent()) return;
      if (image != null) await pending.enqueue(pin, image);
    }
    if (!isCurrent()) return;
    await ref.read(pendingPinUploaderProvider).uploadAll(isActive: isCurrent);
  }
}
