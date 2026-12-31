import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/group_repository.dart';
import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/widgets/group_selector/service/group_order_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'group_service.g.dart';

final groupMetadataLoaderProvider = Provider<GroupMetadataLoader>(
  (ref) => GroupMetadataLoader(ref, ref.watch(accountSessionProvider)),
);

class GroupMetadataLoader {
  GroupMetadataLoader(this.ref, this.session);

  final AccountSession session;

  final Ref ref;
  final Map<String, Future<GroupEntity?>> _activeLoads = {};

  Future<GroupEntity?> load(String groupId) {
    if (!session.isActive) return Future.value();
    final activeLoad = _activeLoads[groupId];
    if (activeLoad != null) return activeLoad;

    final load = _load(groupId);
    _activeLoads[groupId] = load;
    unawaited(
      load.then<void>(
        (_) {
          if (identical(_activeLoads[groupId], load)) {
            _activeLoads.remove(groupId);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_activeLoads[groupId], load)) {
            _activeLoads.remove(groupId);
          }
        },
      ),
    );
    return load;
  }

  Future<GroupEntity?> _load(String groupId) async {
    final groupRepository = ref.read(groupRepositoryProvider);
    final groupsApi = ref.read(groupApiProvider);
    final initialGroup = await groupRepository.get(groupId);
    if (!session.isActive) return null;

    if (initialGroup != null && !initialGroup.onlySession) {
      return initialGroup;
    }

    final groupDto = await groupsApi.getGroup(groupId);
    if (!session.isActive) return null;
    if (groupDto == null) {
      if (initialGroup?.onlySession == true) {
        await groupRepository.delete(groupId);
      }
      return null;
    }

    registerGroupImageUrls(ref, groupDto);
    final latestGroup = await groupRepository.get(groupId);
    if (!session.isActive) return null;
    final latestUserGroups =
        ref.read(userGroupServiceProvider).value ?? const <GroupEntity>[];
    if (initialGroup?.userIsMember == true && latestGroup == null) {
      return null;
    }
    final isCurrentUserGroup =
        latestGroup?.userIsMember == true ||
        latestUserGroups.any((group) => group.groupId == groupId);
    final groupEntity = GroupEntity.fromGroupDto(
      groupDto,
      !isCurrentUserGroup,
      isCurrentUserGroup,
      keepAlive: isCurrentUserGroup,
      isActivated: latestGroup?.isActivated ?? isCurrentUserGroup,
    );
    await groupRepository.put(groupEntity);
    return session.isActive ? groupEntity : null;
  }
}

final groupMetadataProvider = StreamProvider.autoDispose
    .family<GroupEntity?, String>((ref, groupId) async* {
      final keepAlive = ref.keepAlive();
      try {
        if (ref.read(userGroupServiceProvider.exists)) {
          final userGroups = ref.read(userGroupServiceProvider).value;
          final known = userGroups
              ?.where((group) => group.groupId == groupId)
              .firstOrNull;
          if (known != null) {
            yield known;
            yield* ref.read(groupRepositoryProvider).watchById(groupId);
            return;
          }
        }
        final group = await ref.read(groupMetadataLoaderProvider).load(groupId);
        if (group == null) {
          yield null;
          return;
        }
        yield* ref.read(groupRepositoryProvider).watchById(groupId);
      } finally {
        keepAlive.close();
      }
    });

@riverpod
class UserGroupService extends _$UserGroupService {
  late IGroupRepository _groupRepository;
  late MembersApi _membersApi;
  late GroupsApi _groupsApi;
  late IPinRepository _pinRepository;
  late PinsApi _pinsApi;
  late String _userId;

  @override
  Stream<List<GroupEntity>> build() {
    _groupRepository = ref.watch(groupRepositoryProvider);
    _membersApi = ref.watch(memberApiProvider);
    _groupsApi = ref.watch(groupApiProvider);
    _pinRepository = ref.watch(pinRepositoryProvider);
    _pinsApi = ref.watch(pinApiProvider);
    _userId = ref.watch(userIdProvider);

    return _groupRepository.watchUserGroups();
  }

  Future<void> sync(DateTime? lastSeen) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return;
    final remoteGroups = await _groupsApi.getGroupsByIds(
      userId: _userId,
      withUser: true,
      withImages: true,
      updatedAfter: lastSeen,
    );
    if (!isCurrent()) return;
    if (remoteGroups == null) throw Exception("no sync possible");
    for (final groupId in remoteGroups.deleted) {
      if (!isCurrent()) return;
      await _syncLeave(groupId);
    }
    for (final group in remoteGroups.items) {
      if (!isCurrent()) return;
      await _syncJoin(group);
    }
  }

  Future<void> _syncJoin(
    GroupDto groupDto, {
    bool toleratePinSyncErrors = false,
  }) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return;
    final groupRepository = _groupRepository;
    final pinRepository = _pinRepository;
    final pinsApi = _pinsApi;
    final groupId = groupDto.id;
    final library = ref.read(photoLibraryProvider.exists)
        ? ref.read(photoLibraryProvider)
        : null;
    final writeStarted = library?.beginWrite();
    registerGroupImageUrls(ref, groupDto);
    final groupEntity = GroupEntity.fromGroupDto(
      groupDto,
      false,
      true,
      keepAlive: true,
      isActivated: true,
    );
    await groupRepository.put(groupEntity);

    try {
      await _syncGroupPins(
        ref,
        pinRepository,
        pinsApi,
        groupId,
        onlySession: false,
        keepAlive: true,
      );
    } catch (_) {
      if (!toleratePinSyncErrors) rethrow;
    }

    if (!isCurrent()) return;
    if (library != null) {
      library.restoreGroupAccess(groupId, startedAt: writeStarted!);
    }
    registerGroupImageUrls(ref, groupDto);
  }

  Future<void> _syncLeave(String groupId) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return;
    final groupRepository = _groupRepository;
    final pinRepository = _pinRepository;
    await ref.read(photoLibraryProvider).removeGroup(groupId);
    if (!isCurrent()) return;
    await groupRepository.delete(groupId);
    if (!isCurrent()) return;
    await pinRepository.updateKeepAlive(groupId, false, true);
    if (!isCurrent()) return;
    unawaited(ref.read(photoLibraryProvider).reloadAfterLeaving(groupId));
  }

  Future<String?> joinGroup(String groupId, {String? inviteUrl}) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return "Session ended";
    try {
      final result = await _membersApi.joinGroup(
        groupId,
        _userId,
        inviteUrl: inviteUrl,
      );
      if (!isCurrent()) return "Session ended";
      if (result != null) {
        await _syncJoin(result, toleratePinSyncErrors: true);
      } else {
        return "Failed to join group remotely";
      }
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Failed to sync joined group";
    }
    return null;
  }

  Future<String?> leaveGroup(String groupId) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return "Session ended";
    try {
      await _membersApi.deleteMemberFromGroup(groupId, _userId);
      if (!isCurrent()) return "Session ended";
      await _syncLeave(groupId);
    } on ApiException catch (_) {
      return "Failed ro leave group";
    }
    return null;
  }

  Future<void> setIsActive(String groupId, bool active) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return;
    final group = await _groupRepository.get(groupId);
    if (!isCurrent()) return;
    if (group != null) {
      group.isActivated = active;
      await _groupRepository.put(group);
    }
  }

  Future<void> setIsActiveMultiple(List<String> groupIds, bool active) async {
    if (groupIds.isEmpty) return;
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return;
    final groups = await _groupRepository.getList(groupIds);
    if (!isCurrent()) return;
    final updated = <GroupEntity>[];
    for (final group in groups) {
      if (group != null && group.isActivated != active) {
        group.isActivated = active;
        updated.add(group);
      }
    }
    if (updated.isNotEmpty) {
      await _groupRepository.putMultiple(updated);
    }
  }

  Future<String?> createGroup({
    required String name,
    required String description,
    required String? link,
    required Uint8List profileImage,
    required int visibility,
    required String groupAdmin,
  }) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return "Session ended";
    final groupRepository = _groupRepository;
    try {
      final result = await _groupsApi.addGroup(
        CreateGroupDto(
          name: name,
          description: description,
          link: link,
          profileImage: base64Encode(profileImage),
          visibility: visibility,
          groupAdmin: groupAdmin,
        ),
      );
      if (!isCurrent()) return "Session ended";
      if (result != null) {
        registerGroupImageUrls(ref, result);
        final entity = GroupEntity.fromGroupDto(
          result,
          false,
          true,
          isActivated: true,
          keepAlive: true,
        );
        await groupRepository.put(entity);
        ref.invalidate(userXpProvider(_userId));
        return null;
      } else {
        return "Failed to create group remotely unexpectedly";
      }
    } on ApiException catch (e) {
      return e.message;
    }
  }

  Future<String?> editGroup({
    required String groupId,
    required String name,
    required String description,
    required String? link,
    required Uint8List profileImage,
    required int visibility,
    required String? groupAdmin,
  }) => updateGroup(
    UpdateGroupDto(
      name: name,
      description: description,
      link: link,
      profileImage: base64Encode(profileImage),
      visibility: visibility,
      groupAdmin: groupAdmin,
    ),
    groupId,
  );

  Future<String?> updateGroup(UpdateGroupDto data, String groupId) async {
    final isCurrent = accountOperation(ref);
    if (!isCurrent()) return "Session ended";
    final groupRepository = _groupRepository;
    try {
      final result = await _groupsApi.updateGroup(groupId, data);
      if (!isCurrent()) return "Session ended";
      if (result != null) {
        registerGroupImageUrls(ref, result);
        final entity = GroupEntity.fromGroupDto(
          result,
          false,
          true,
          isActivated: true,
          keepAlive: true,
        );
        await groupRepository.put(entity);

        if (!isCurrent()) return "Session ended";
        if (data.profileImage != null) {
          await _refreshGroupImagesInBackground(ref, result);
          if (!isCurrent()) return "Session ended";
        }
        registerGroupImageUrls(ref, result);
      } else {
        return "Failed to update group remotely";
      }
    } catch (e) {
      return e.toString();
    }
    return null;
  }
}

Future<void> _refreshGroupImagesInBackground(Ref ref, GroupDto groupDto) async {
  final isCurrent = accountOperation(ref);
  await replaceRemoteImage(
    ref,
    kind: RemoteImageKind.group,
    id: groupDto.id,
    thumbnailUrl: groupDto.profileImageSmall,
    imageUrl: groupDto.profileImage,
  );
  if (!ref.mounted || !isCurrent()) return;
  await replaceRemoteImage(
    ref,
    kind: RemoteImageKind.groupPin,
    id: groupDto.id,
    thumbnailUrl: groupDto.pinImage,
    imageUrl: groupDto.pinImage,
  );
  if (!ref.mounted || !isCurrent()) return;
  final imageSources = <(IImageRepository, String?)>[
    (ref.read(groupProfileRepoProvider), groupDto.profileImage),
    (ref.read(groupProfileSmallRepoProvider), groupDto.profileImageSmall),
  ];

  for (final (repository, url) in imageSources) {
    if (url == null || url.isEmpty) continue;
    unawaited(
      repository
          .overrideUrl(groupDto.id, url, true)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {
              reportFailure(FailureSite.profileImages, error, stack);
            },
          ),
    );
  }
}

Future<void> _syncGroupPins(
  Ref ref,
  IPinRepository pinRepository,
  PinsApi pinsApi,
  String groupId, {
  required bool onlySession,
  required bool keepAlive,
}) async {
  final isCurrent = accountOperation(ref);
  const pageSize = 100;
  final received = <String>{};
  DateTime? beforeCreationDate;
  String? beforeId;
  for (var page = 0; ; page++) {
    if (!isCurrent()) return;
    final pins = await pinsApi.getPinImagesByIds(
      groupId: groupId,
      withImage: false,
      page: page,
      size: pageSize,
      beforeCreationDate: beforeCreationDate,
      beforeId: beforeId,
    );
    if (pins == null || !isCurrent()) return;

    if (pins.deleted.isNotEmpty) {
      await pinRepository.deleteMultiple(pins.deleted);
      if (!isCurrent()) return;
    }
    for (final pin in pins.items) {
      registerPinImageUrl(ref, pin);
    }
    final pinEntities = pins.items
        .where((pin) => received.add(pin.id))
        .map((pin) => PinEntity.fromDto(pin, onlySession, keepAlive: keepAlive))
        .toList();
    await pinRepository.putMultiple(pinEntities);
    if (!isCurrent()) return;
    if (pins.items.isEmpty) break;
    final last = pins.items.last;
    final cursorRepeated =
        beforeCreationDate == last.creationDate && beforeId == last.id;
    beforeCreationDate = last.creationDate;
    beforeId = last.id;
    if (pins.items.length < pageSize || cursorRepeated) break;
  }
}

@riverpod
Future<Set<GroupEntity>> activeGroups(Ref ref) async {
  return await ref.watch(
    userGroupServiceProvider.selectAsync(
      (groups) => groups.where((t) => t.isActivated == true).toSet(),
    ),
  );
}

@riverpod
Future<List<GroupEntity>> orderedGroups(Ref ref) async {
  final groupOrder = ref.watch(groupOrderServiceProvider);
  final groups = await ref.watch(userGroupServiceProvider.future);
  final groupList = groups.toList();
  groupList.sort(
    (a, b) => groupOrder.indexOf(a.groupId) - groupOrder.indexOf(b.groupId),
  );
  return groupList;
}
