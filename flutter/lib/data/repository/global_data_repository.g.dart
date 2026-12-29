// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'global_data_repository.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(secureStorage)
final secureStorageProvider = SecureStorageProvider._();

final class SecureStorageProvider
    extends $FunctionalProvider<ISecureStorage, ISecureStorage, ISecureStorage>
    with $Provider<ISecureStorage> {
  SecureStorageProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secureStorageProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secureStorageHash();

  @$internal
  @override
  $ProviderElement<ISecureStorage> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ISecureStorage create(Ref ref) {
    return secureStorage(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ISecureStorage value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ISecureStorage>(value),
    );
  }
}

String _$secureStorageHash() => r'2a7abad3ddb7b39ce52d644829738e6bd0f1ca7c';

@ProviderFor(globalDataRepository)
final globalDataRepositoryProvider = GlobalDataRepositoryProvider._();

final class GlobalDataRepositoryProvider
    extends
        $FunctionalProvider<
          GlobalDataRepository,
          GlobalDataRepository,
          GlobalDataRepository
        >
    with $Provider<GlobalDataRepository> {
  GlobalDataRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'globalDataRepositoryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$globalDataRepositoryHash();

  @$internal
  @override
  $ProviderElement<GlobalDataRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  GlobalDataRepository create(Ref ref) {
    return globalDataRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlobalDataRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlobalDataRepository>(value),
    );
  }
}

String _$globalDataRepositoryHash() =>
    r'52018c90eb3d4d4a9b0367097eaa4aa0695da2f0';

@ProviderFor(globalDataOnce)
final globalDataOnceProvider = GlobalDataOnceProvider._();

final class GlobalDataOnceProvider
    extends $FunctionalProvider<GlobalDataDto, GlobalDataDto, GlobalDataDto>
    with $Provider<GlobalDataDto> {
  GlobalDataOnceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'globalDataOnceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$globalDataOnceHash();

  @$internal
  @override
  $ProviderElement<GlobalDataDto> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GlobalDataDto create(Ref ref) {
    return globalDataOnce(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlobalDataDto value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlobalDataDto>(value),
    );
  }
}

String _$globalDataOnceHash() => r'94d894761acf917a095162ba6b7f044cef140fee';
