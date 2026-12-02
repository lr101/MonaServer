// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pin_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(PinUserService)
final pinUserServiceProvider = PinUserServiceFamily._();

final class PinUserServiceProvider
    extends $StreamNotifierProvider<PinUserService, List<PinEntity>> {
  PinUserServiceProvider._({
    required PinUserServiceFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinUserServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinUserServiceHash();

  @override
  String toString() {
    return r'pinUserServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  PinUserService create() => PinUserService();

  @override
  bool operator ==(Object other) {
    return other is PinUserServiceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinUserServiceHash() => r'723cb0578fbe5d84352479376e992bbbea54e140';

final class PinUserServiceFamily extends $Family
    with
        $ClassFamilyOverride<
          PinUserService,
          AsyncValue<List<PinEntity>>,
          List<PinEntity>,
          Stream<List<PinEntity>>,
          String
        > {
  PinUserServiceFamily._()
    : super(
        retry: null,
        name: r'pinUserServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PinUserServiceProvider call(String userId) =>
      PinUserServiceProvider._(argument: userId, from: this);

  @override
  String toString() => r'pinUserServiceProvider';
}

abstract class _$PinUserService extends $StreamNotifier<List<PinEntity>> {
  late final _$args = ref.$arg as String;
  String get userId => _$args;

  Stream<List<PinEntity>> build(String userId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<PinEntity>>, List<PinEntity>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<PinEntity>>, List<PinEntity>>,
              AsyncValue<List<PinEntity>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(pinById)
final pinByIdProvider = PinByIdFamily._();

final class PinByIdProvider
    extends
        $FunctionalProvider<
          AsyncValue<PinEntity?>,
          PinEntity?,
          Stream<PinEntity?>
        >
    with $FutureModifier<PinEntity?>, $StreamProvider<PinEntity?> {
  PinByIdProvider._({
    required PinByIdFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinByIdProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinByIdHash();

  @override
  String toString() {
    return r'pinByIdProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<PinEntity?> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<PinEntity?> create(Ref ref) {
    final argument = this.argument as String;
    return pinById(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PinByIdProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinByIdHash() => r'233854e7a29b51a025546be49edbbf761d26d846';

final class PinByIdFamily extends $Family
    with $FunctionalFamilyOverride<Stream<PinEntity?>, String> {
  PinByIdFamily._()
    : super(
        retry: null,
        name: r'pinByIdProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PinByIdProvider call(String pinId) =>
      PinByIdProvider._(argument: pinId, from: this);

  @override
  String toString() => r'pinByIdProvider';
}

@ProviderFor(PinGroupServiceUnfiltered)
final pinGroupServiceUnfilteredProvider = PinGroupServiceUnfilteredFamily._();

final class PinGroupServiceUnfilteredProvider
    extends
        $StreamNotifierProvider<PinGroupServiceUnfiltered, List<PinEntity>> {
  PinGroupServiceUnfilteredProvider._({
    required PinGroupServiceUnfilteredFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinGroupServiceUnfilteredProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinGroupServiceUnfilteredHash();

  @override
  String toString() {
    return r'pinGroupServiceUnfilteredProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  PinGroupServiceUnfiltered create() => PinGroupServiceUnfiltered();

  @override
  bool operator ==(Object other) {
    return other is PinGroupServiceUnfilteredProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinGroupServiceUnfilteredHash() =>
    r'3c2d022d35cbb76fdbcca3cfa922bfedc836d0b9';

final class PinGroupServiceUnfilteredFamily extends $Family
    with
        $ClassFamilyOverride<
          PinGroupServiceUnfiltered,
          AsyncValue<List<PinEntity>>,
          List<PinEntity>,
          Stream<List<PinEntity>>,
          String
        > {
  PinGroupServiceUnfilteredFamily._()
    : super(
        retry: null,
        name: r'pinGroupServiceUnfilteredProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PinGroupServiceUnfilteredProvider call(String groupId) =>
      PinGroupServiceUnfilteredProvider._(argument: groupId, from: this);

  @override
  String toString() => r'pinGroupServiceUnfilteredProvider';
}

abstract class _$PinGroupServiceUnfiltered
    extends $StreamNotifier<List<PinEntity>> {
  late final _$args = ref.$arg as String;
  String get groupId => _$args;

  Stream<List<PinEntity>> build(String groupId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<PinEntity>>, List<PinEntity>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<PinEntity>>, List<PinEntity>>,
              AsyncValue<List<PinEntity>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(PinGroupRefreshErrorState)
final pinGroupRefreshErrorStateProvider = PinGroupRefreshErrorStateFamily._();

final class PinGroupRefreshErrorStateProvider
    extends
        $NotifierProvider<PinGroupRefreshErrorState, PinGroupRefreshError?> {
  PinGroupRefreshErrorStateProvider._({
    required PinGroupRefreshErrorStateFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinGroupRefreshErrorStateProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinGroupRefreshErrorStateHash();

  @override
  String toString() {
    return r'pinGroupRefreshErrorStateProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  PinGroupRefreshErrorState create() => PinGroupRefreshErrorState();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PinGroupRefreshError? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PinGroupRefreshError?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PinGroupRefreshErrorStateProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinGroupRefreshErrorStateHash() =>
    r'673e04a14be1a5a110fb74dfdceb322e3ee858a0';

final class PinGroupRefreshErrorStateFamily extends $Family
    with
        $ClassFamilyOverride<
          PinGroupRefreshErrorState,
          PinGroupRefreshError?,
          PinGroupRefreshError?,
          PinGroupRefreshError?,
          String
        > {
  PinGroupRefreshErrorStateFamily._()
    : super(
        retry: null,
        name: r'pinGroupRefreshErrorStateProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PinGroupRefreshErrorStateProvider call(String groupId) =>
      PinGroupRefreshErrorStateProvider._(argument: groupId, from: this);

  @override
  String toString() => r'pinGroupRefreshErrorStateProvider';
}

abstract class _$PinGroupRefreshErrorState
    extends $Notifier<PinGroupRefreshError?> {
  late final _$args = ref.$arg as String;
  String get groupId => _$args;

  PinGroupRefreshError? build(String groupId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PinGroupRefreshError?, PinGroupRefreshError?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PinGroupRefreshError?, PinGroupRefreshError?>,
              PinGroupRefreshError?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(pinGroupService)
final pinGroupServiceProvider = PinGroupServiceFamily._();

final class PinGroupServiceProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<PinEntity>>,
          List<PinEntity>,
          FutureOr<List<PinEntity>>
        >
    with $FutureModifier<List<PinEntity>>, $FutureProvider<List<PinEntity>> {
  PinGroupServiceProvider._({
    required PinGroupServiceFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinGroupServiceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinGroupServiceHash();

  @override
  String toString() {
    return r'pinGroupServiceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<PinEntity>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<PinEntity>> create(Ref ref) {
    final argument = this.argument as String;
    return pinGroupService(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PinGroupServiceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinGroupServiceHash() => r'ab4a51f63369d2cd4e5dee179988e9270c264a66';

final class PinGroupServiceFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<PinEntity>>, String> {
  PinGroupServiceFamily._()
    : super(
        retry: null,
        name: r'pinGroupServiceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  PinGroupServiceProvider call(String groupId) =>
      PinGroupServiceProvider._(argument: groupId, from: this);

  @override
  String toString() => r'pinGroupServiceProvider';
}

/// Locally known group pins, including unsent drafts, for live displays such
/// as the map and feed. A failed server refresh must not hide them: the
/// refresh error stays visible through [pinGroupServiceProvider] for views
/// that present group totals.

@ProviderFor(pinGroupLocalPins)
final pinGroupLocalPinsProvider = PinGroupLocalPinsFamily._();

/// Locally known group pins, including unsent drafts, for live displays such
/// as the map and feed. A failed server refresh must not hide them: the
/// refresh error stays visible through [pinGroupServiceProvider] for views
/// that present group totals.

final class PinGroupLocalPinsProvider
    extends
        $FunctionalProvider<List<PinEntity>, List<PinEntity>, List<PinEntity>>
    with $Provider<List<PinEntity>> {
  /// Locally known group pins, including unsent drafts, for live displays such
  /// as the map and feed. A failed server refresh must not hide them: the
  /// refresh error stays visible through [pinGroupServiceProvider] for views
  /// that present group totals.
  PinGroupLocalPinsProvider._({
    required PinGroupLocalPinsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pinGroupLocalPinsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pinGroupLocalPinsHash();

  @override
  String toString() {
    return r'pinGroupLocalPinsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<List<PinEntity>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<PinEntity> create(Ref ref) {
    final argument = this.argument as String;
    return pinGroupLocalPins(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<PinEntity> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<PinEntity>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PinGroupLocalPinsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pinGroupLocalPinsHash() => r'4706c2983fb20a1b127461e5f54a4e553ae40c62';

/// Locally known group pins, including unsent drafts, for live displays such
/// as the map and feed. A failed server refresh must not hide them: the
/// refresh error stays visible through [pinGroupServiceProvider] for views
/// that present group totals.

final class PinGroupLocalPinsFamily extends $Family
    with $FunctionalFamilyOverride<List<PinEntity>, String> {
  PinGroupLocalPinsFamily._()
    : super(
        retry: null,
        name: r'pinGroupLocalPinsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Locally known group pins, including unsent drafts, for live displays such
  /// as the map and feed. A failed server refresh must not hide them: the
  /// refresh error stays visible through [pinGroupServiceProvider] for views
  /// that present group totals.

  PinGroupLocalPinsProvider call(String groupId) =>
      PinGroupLocalPinsProvider._(argument: groupId, from: this);

  @override
  String toString() => r'pinGroupLocalPinsProvider';
}

@ProviderFor(pinService)
final pinServiceProvider = PinServiceProvider._();

final class PinServiceProvider
    extends $FunctionalProvider<PinService, PinService, PinService>
    with $Provider<PinService> {
  PinServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pinServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pinServiceHash();

  @$internal
  @override
  $ProviderElement<PinService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PinService create(Ref ref) {
    return pinService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PinService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PinService>(value),
    );
  }
}

String _$pinServiceHash() => r'125f27d3d84ea8c990785b11cf252759f4176706';

@ProviderFor(activatedPinsWithoutLoading)
final activatedPinsWithoutLoadingProvider =
    ActivatedPinsWithoutLoadingProvider._();

final class ActivatedPinsWithoutLoadingProvider
    extends $FunctionalProvider<Set<PinEntity>, Set<PinEntity>, Set<PinEntity>>
    with $Provider<Set<PinEntity>> {
  ActivatedPinsWithoutLoadingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activatedPinsWithoutLoadingProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activatedPinsWithoutLoadingHash();

  @$internal
  @override
  $ProviderElement<Set<PinEntity>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Set<PinEntity> create(Ref ref) {
    return activatedPinsWithoutLoading(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<PinEntity> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<PinEntity>>(value),
    );
  }
}

String _$activatedPinsWithoutLoadingHash() =>
    r'b46ad87ce8ac6de881236591b3d57c6e3760566e';

@ProviderFor(sortedActivatedPins)
final sortedActivatedPinsProvider = SortedActivatedPinsProvider._();

final class SortedActivatedPinsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<PinEntity>>,
          AsyncValue<List<PinEntity>>,
          AsyncValue<List<PinEntity>>
        >
    with $Provider<AsyncValue<List<PinEntity>>> {
  SortedActivatedPinsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sortedActivatedPinsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sortedActivatedPinsHash();

  @$internal
  @override
  $ProviderElement<AsyncValue<List<PinEntity>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AsyncValue<List<PinEntity>> create(Ref ref) {
    return sortedActivatedPins(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<List<PinEntity>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<List<PinEntity>>>(value),
    );
  }
}

String _$sortedActivatedPinsHash() =>
    r'8ece6c04f815327d617e61aa3a22279e85832ff6';

@ProviderFor(sortedGroupPins)
final sortedGroupPinsProvider = SortedGroupPinsFamily._();

final class SortedGroupPinsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<PinEntity>?>,
          List<PinEntity>?,
          FutureOr<List<PinEntity>?>
        >
    with $FutureModifier<List<PinEntity>?>, $FutureProvider<List<PinEntity>?> {
  SortedGroupPinsProvider._({
    required SortedGroupPinsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'sortedGroupPinsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sortedGroupPinsHash();

  @override
  String toString() {
    return r'sortedGroupPinsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<PinEntity>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<PinEntity>?> create(Ref ref) {
    final argument = this.argument as String;
    return sortedGroupPins(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is SortedGroupPinsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sortedGroupPinsHash() => r'b50b036f312a2b0383c9e505a14257fd8cdecfbf';

final class SortedGroupPinsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<PinEntity>?>, String> {
  SortedGroupPinsFamily._()
    : super(
        retry: null,
        name: r'sortedGroupPinsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  SortedGroupPinsProvider call(String groupId) =>
      SortedGroupPinsProvider._(argument: groupId, from: this);

  @override
  String toString() => r'sortedGroupPinsProvider';
}
