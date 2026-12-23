// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'image_repository.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(groupProfileRepo)
final groupProfileRepoProvider = GroupProfileRepoProvider._();

final class GroupProfileRepoProvider
    extends
        $FunctionalProvider<
          IImageRepository,
          IImageRepository,
          IImageRepository
        >
    with $Provider<IImageRepository> {
  GroupProfileRepoProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'groupProfileRepoProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$groupProfileRepoHash();

  @$internal
  @override
  $ProviderElement<IImageRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IImageRepository create(Ref ref) {
    return groupProfileRepo(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IImageRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IImageRepository>(value),
    );
  }
}

String _$groupProfileRepoHash() => r'4a7b492c4718d49dfa0526cfb368dd6839612243';

@ProviderFor(groupProfileSmallRepo)
final groupProfileSmallRepoProvider = GroupProfileSmallRepoProvider._();

final class GroupProfileSmallRepoProvider
    extends
        $FunctionalProvider<
          IImageRepository,
          IImageRepository,
          IImageRepository
        >
    with $Provider<IImageRepository> {
  GroupProfileSmallRepoProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'groupProfileSmallRepoProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$groupProfileSmallRepoHash();

  @$internal
  @override
  $ProviderElement<IImageRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IImageRepository create(Ref ref) {
    return groupProfileSmallRepo(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IImageRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IImageRepository>(value),
    );
  }
}

String _$groupProfileSmallRepoHash() =>
    r'eafb39e3fb6e798da0c522dbc53674d710e248d2';

@ProviderFor(userImageRepo)
final userImageRepoProvider = UserImageRepoProvider._();

final class UserImageRepoProvider
    extends
        $FunctionalProvider<
          IImageRepository,
          IImageRepository,
          IImageRepository
        >
    with $Provider<IImageRepository> {
  UserImageRepoProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'userImageRepoProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$userImageRepoHash();

  @$internal
  @override
  $ProviderElement<IImageRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IImageRepository create(Ref ref) {
    return userImageRepo(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IImageRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IImageRepository>(value),
    );
  }
}

String _$userImageRepoHash() => r'29a0ffe8b3d251d9faf79b2de54617537a0cbd8d';

@ProviderFor(pinImageRepository)
final pinImageRepositoryProvider = PinImageRepositoryProvider._();

final class PinImageRepositoryProvider
    extends
        $FunctionalProvider<
          IImageRepository,
          IImageRepository,
          IImageRepository
        >
    with $Provider<IImageRepository> {
  PinImageRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pinImageRepositoryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pinImageRepositoryHash();

  @$internal
  @override
  $ProviderElement<IImageRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IImageRepository create(Ref ref) {
    return pinImageRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IImageRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IImageRepository>(value),
    );
  }
}

String _$pinImageRepositoryHash() =>
    r'00d3461cb749edafe0dd60cff44ec42ff59230cf';
