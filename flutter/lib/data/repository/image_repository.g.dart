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

String _$groupProfileRepoHash() => r'12f64484ae612963726ba8be92705e03037636c2';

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
    r'f43b99421cfc4bbbf9b3c7a683c1d720fa5aa87a';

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

String _$userImageRepoHash() => r'5da98b75faa62e8eefe7861afdc4656dcfac5074';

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
    r'87a21492eb0b66ebedbd45cfde2ca1c6bbc64572';
