import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/entity/user_entity.dart';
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
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/like_service.dart';
import 'package:buff_lisa/data/service/pending_pin_uploader.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/progression/data/group_achievement_provider.dart';
import 'package:buff_lisa/features/progression/data/group_xp_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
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
  final removed = localGroupIds.toSet();
  removed.removeWhere(remoteGroupIds.contains);
  return removed;
}

/// Whether this session's data was downloaded at least once. Until then an
/// empty local list means "not loaded yet", not "there is nothing".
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
    final startedAt = DateTime.now();
    try {
      // The watermark is only valid together with the data it describes. If the
      // local database is empty, request everything again.
      final localGroups = await _groupRepository.watchUserGroups().first;
      if (!isCurrent()) return;
      final lastSeen = localGroups.isEmpty
          ? null
          : ref.read(lastSeenProvider(key));
      Object? firstError;
      StackTrace? firstStackTrace;
      Set<String> deletedPinIds = const {};
      var pulled = false;
      try {
        deletedPinIds = await _syncFromBackend(lastSeen, isCurrent);
        pulled = true;
      } catch (error, stackTrace) {
        firstError = error;
        firstStackTrace = stackTrace;
      }
      if (!isCurrent()) return;
      try {
        await _syncCurrentUser(isCurrent);
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
      if (!isCurrent()) return;
      try {
        // A failed remote pull must not prevent an already-saved post from
        // getting its next upload attempt on app open or resume.
        await _syncOfflinePins(isCurrent);
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
      if (!isCurrent()) return;
      if (pulled) {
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
      ref.read(lastSeenProvider(key).notifier).setLastSeen(startedAt);
      state = SyncState.finished;
      if (_lastRunFailed) {
        // These reads may have used up their own retries during the outage.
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

  /// Refreshes the signed-in user's own details. The profile must not depend on
  /// a screen having loaded them, and edits from other devices must arrive.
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
    // A profile edit saved during the request is newer than this response.
    final latest = await users.get(userId);
    if (!isCurrent()) return;
    if (latest != null &&
        (before == null || !before.hasSameDetailsAs(latest))) {
      return;
    }
    await users.put(UserEntity.fromDto(user, false, keepAlive: true));
  }

  Future<Set<String>> _syncFromBackend(
    DateTime? lastSeen,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return const {};
    final groupRepository = _groupRepository;
    final pinRepository = _pinRepository;
    final response = await _pinsApi.callSync(lastSeen: lastSeen);
    if (!isCurrent()) return const {};
    if (response == null) {
      throw Exception("no sync possible");
    }

    final localUserGroups = await groupRepository.watchUserGroups().first;
    if (!isCurrent()) return const {};
    for (final groupId in removedUserGroupIds(
      localUserGroups.map((group) => group.groupId),
      response,
    )) {
      if (!isCurrent()) return const {};
      await ref.read(photoLibraryProvider).removeGroup(groupId);
      if (!isCurrent()) return const {};
      await groupRepository.delete(groupId);
      if (!isCurrent()) return const {};
      await pinRepository.updateKeepAlive(groupId, false, true);
    }

    if (!isCurrent()) return const {};
    if (response.deletedPins.isNotEmpty) {
      final affectedGroups = <String>{};
      for (final pinId in response.deletedPins) {
        if (!isCurrent()) return const {};
        final deletedPin = await pinRepository.get(pinId);
        if (!isCurrent()) return const {};
        if (deletedPin != null) affectedGroups.add(deletedPin.groupId);
      }
      await pinRepository.deleteMultiple(response.deletedPins);
      if (!isCurrent()) return const {};
      await ref.read(photoLibraryProvider).removePins(response.deletedPins);
      for (final groupId in affectedGroups) {
        ref.invalidate(groupAchievementsProvider(groupId));
      }
    }

    for (final groupUpdate in response.groupUpdates) {
      if (!isCurrent()) return const {};
      final groupDto = groupUpdate.group;
      registerGroupImageUrls(ref, groupDto);
      final existingGroup = await groupRepository.get(groupDto.id);
      if (!isCurrent()) return const {};
      final syncedPinStyle = groupDto.pinStyle?.value ?? 'classic';
      final achievementStateChanged =
          existingGroup == null ||
          existingGroup.pinStyle != syncedPinStyle ||
          (groupDto.lastUpdated != null &&
              groupDto.lastUpdated != existingGroup.lastUpdated);
      await groupRepository.put(
        GroupEntity.fromGroupDto(
          groupDto,
          false,
          true,
          keepAlive: true,
          isActivated: existingGroup?.isActivated ?? true,
        ),
      );

      if (achievementStateChanged) {
        ref.invalidate(groupAchievementsProvider(groupDto.id));
      }

      if (!isCurrent()) return const {};
      if (groupUpdate.pinsAdded.isNotEmpty) {
        for (final pin in groupUpdate.pinsAdded) {
          registerPinImageUrl(ref, pin);
        }
        await pinRepository.putMultiple(
          groupUpdate.pinsAdded
              .map((pin) => PinEntity.fromDto(pin, false))
              .toList(),
        );
        if (!isCurrent()) return const {};
        await ref
            .read(photoLibraryProvider)
            .ingestOriginals(groupUpdate.pinsAdded);
        if (!isCurrent()) return const {};
        await ref
            .read(photoLibraryProvider)
            .refreshGallery(PhotoScope(groupId: groupDto.id));
        final creatorIds = groupUpdate.pinsAdded
            .map((pin) => pin.creationUser)
            .toSet();
        for (final creatorId in creatorIds) {
          ref.invalidate(userXpProvider(creatorId));
        }
        ref.invalidate(groupProgressionProvider(groupDto.id));
        ref.invalidate(groupAchievementsProvider(groupDto.id));
      }

      if (!isCurrent()) return const {};
      prefetchGroupMediaInBackground(ref, groupDto, keepAlive: true);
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
    final cachedProfilePins = <PinEntity>[];
    if (existingProfile != null) {
      const batchSize = 500;
      for (
        var start = 0;
        start < existingProfile.pins.length;
        start += batchSize
      ) {
        final pinIds = existingProfile.pins
            .skip(start)
            .take(batchSize)
            .toList();
        cachedProfilePins.addAll(
          (await _pinRepository.getList(pinIds)).whereType<PinEntity>(),
        );
      }
    }
    if (!isCurrent()) return;
    final cachedProfilePinIds = cachedProfilePins
        .map((pin) => pin.pinId)
        .toSet();
    final hasMissingProfilePins =
        existingProfile != null &&
        existingProfile.pins.any(
          (pinId) => !cachedProfilePinIds.contains(pinId),
        );

    // Store the start of this walk as the next incremental watermark. If a pin
    // changes while pages are loading, the next sync will include that change.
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

    // Publishing the index last prevents a profile opened during sync from
    // seeing a partially cached set of photos and metadata.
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
    // Upgrade Android drafts made by earlier versions into the shared outbox.
    for (final pin in (await _pinRepository.getAll()).where(
      (item) => item.lastSynced == null && item.creator == owner,
    )) {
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
