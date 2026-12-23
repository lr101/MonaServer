// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'group_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(UserGroupService)
final userGroupServiceProvider = UserGroupServiceProvider._();

final class UserGroupServiceProvider
    extends $StreamNotifierProvider<UserGroupService, List<GroupEntity>> {
  UserGroupServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'userGroupServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$userGroupServiceHash();

  @$internal
  @override
  UserGroupService create() => UserGroupService();
}

String _$userGroupServiceHash() => r'26566247eb36b0b0c16dc0aac26e0c8010fe113b';

abstract class _$UserGroupService extends $StreamNotifier<List<GroupEntity>> {
  Stream<List<GroupEntity>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<GroupEntity>>, List<GroupEntity>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<GroupEntity>>, List<GroupEntity>>,
              AsyncValue<List<GroupEntity>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(activeGroups)
final activeGroupsProvider = ActiveGroupsProvider._();

final class ActiveGroupsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Set<GroupEntity>>,
          Set<GroupEntity>,
          FutureOr<Set<GroupEntity>>
        >
    with $FutureModifier<Set<GroupEntity>>, $FutureProvider<Set<GroupEntity>> {
  ActiveGroupsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeGroupsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeGroupsHash();

  @$internal
  @override
  $FutureProviderElement<Set<GroupEntity>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Set<GroupEntity>> create(Ref ref) {
    return activeGroups(ref);
  }
}

String _$activeGroupsHash() => r'e5d7ef886f3600d64c19bca0f8fc43746086e078';

@ProviderFor(orderedGroups)
final orderedGroupsProvider = OrderedGroupsProvider._();

final class OrderedGroupsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<GroupEntity>>,
          List<GroupEntity>,
          FutureOr<List<GroupEntity>>
        >
    with
        $FutureModifier<List<GroupEntity>>,
        $FutureProvider<List<GroupEntity>> {
  OrderedGroupsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'orderedGroupsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$orderedGroupsHash();

  @$internal
  @override
  $FutureProviderElement<List<GroupEntity>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<GroupEntity>> create(Ref ref) {
    return orderedGroups(ref);
  }
}

String _$orderedGroupsHash() => r'90a66bed9252066fc88c4fd459f456d72505c7ed';
