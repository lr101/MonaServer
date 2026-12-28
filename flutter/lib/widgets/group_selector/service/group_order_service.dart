import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'group_order_service.g.dart';

@riverpod
class GroupOrderService extends _$GroupOrderService {
  static const _listEquality = ListEquality<String>();

  @override
  List<String> build() {
    final userGroupKey = ref.watch(
      userGroupServiceProvider.select(
        (e) => e.value?.map((e) => e.groupId).join('\u0000') ?? '',
      ),
    );
    if (userGroupKey.isEmpty) {
      return [];
    }
    return _syncGroupsWithUserList(userGroupKey.split('\u0000'));
  }

  List<String> _syncGroupsWithUserList(List<String> userGroupList) {
    final sharedPrefs = ref.watch(sharedPreferencesProvider);
    final orderedGroups = sharedPrefs.getStringList('groupOrder') ?? [];
    final userGroupSet = Set<String>.from(userGroupList);
    final List<String> updatedGroups = orderedGroups
        .where(userGroupSet.contains)
        .toList();
    final updatedSet = Set<String>.from(updatedGroups);
    updatedGroups.addAll(
      userGroupList.where((id) => !updatedSet.contains(id)),
    );
    if (!_listEquality.equals(orderedGroups, updatedGroups)) {
      sharedPrefs.setStringList('groupOrder', updatedGroups);
    }
    return updatedGroups;
  }

  void setList(List<String> groupIds) {
    final sharedPrefs = ref.read(sharedPreferencesProvider);
    sharedPrefs.setStringList('groupOrder', groupIds);
    state = groupIds;
  }
}

@riverpod
class GroupActiveService extends _$GroupActiveService {
  @override
  List<String> build() {
    final userGroups = ref.read(userGroupServiceProvider).value ?? [];
    final orderedIds = ref.watch(groupOrderServiceProvider);
    final activeSet = <String>{
      for (final g in userGroups)
        if (g.isActivated) g.groupId,
    };

    return [
      for (final id in orderedIds)
        if (activeSet.contains(id)) id,
    ];
  }

  void toggle(String groupId, bool isActive) {
    final orderedIds = ref.read(groupOrderServiceProvider);
    final currentActiveSet = state.toSet();

    if (!isActive && currentActiveSet.contains(groupId)) {
      currentActiveSet.remove(groupId);
    } else if (isActive && !currentActiveSet.contains(groupId)) {
      currentActiveSet.add(groupId);
    }

    state = orderedIds.where((id) => currentActiveSet.contains(id)).toList();
    ref.read(userGroupServiceProvider.notifier).setIsActive(groupId, isActive);
  }

  void selectAll(List<String> groupIds) {
    final orderedIds = ref.read(groupOrderServiceProvider);
    final currentActiveSet = state.toSet();
    final toActivate = [
      for (final id in groupIds)
        if (!currentActiveSet.contains(id)) id,
    ];
    if (toActivate.isEmpty) return;
    currentActiveSet.addAll(toActivate);
    state = orderedIds.where((id) => currentActiveSet.contains(id)).toList();
    ref
        .read(userGroupServiceProvider.notifier)
        .setIsActiveMultiple(toActivate, true);
  }
}
