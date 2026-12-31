import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

enum RemoteImageKind { pin, user, group, groupPin }

enum RemoteImagePolicy { thumbnail, previewThenFull }

class RemoteImageReference {
  const RemoteImageReference({
    required this.kind,
    required this.id,
    this.photoId,
    this.thumbnailUrl,
    this.imageUrl,
    this.contentRevision = '',
  });
  final RemoteImageKind kind;
  final String id;
  final String? photoId;
  final String? thumbnailUrl;
  final String? imageUrl;
  final String contentRevision;

  @override
  bool operator ==(Object other) =>
      other is RemoteImageReference &&
      kind == other.kind &&
      id == other.id &&
      photoId == other.photoId &&
      thumbnailUrl == other.thumbnailUrl &&
      imageUrl == other.imageUrl &&
      contentRevision == other.contentRevision;
  @override
  int get hashCode =>
      Object.hash(kind, id, photoId, thumbnailUrl, imageUrl, contentRevision);
}

class RemoteImageSource {
  const RemoteImageSource({required this.url, required this.cacheKey});
  final String url;
  final String cacheKey;
}

BatchReadKind _variantKind(RemoteImageKind kind, {required bool small}) =>
    switch (kind) {
      RemoteImageKind.pin =>
        small ? BatchReadKind.pinImageThumbnail : BatchReadKind.pinImage,
      RemoteImageKind.user =>
        small ? BatchReadKind.userImageSmall : BatchReadKind.userImage,
      RemoteImageKind.group =>
        small ? BatchReadKind.groupImageSmall : BatchReadKind.groupImage,
      RemoteImageKind.groupPin => BatchReadKind.groupPinImage,
    };

String _resourceId(RemoteImageKind kind, String id, String? photoId) =>
    kind == RemoteImageKind.pin && photoId != null ? 'photo:$id:$photoId' : id;

typedef RemoteImageDiskCacheProbe = Future<bool> Function(String cacheKey);

Future<bool> defaultRemoteImageDiskCacheProbe(String cacheKey) async {
  try {
    ServicesBinding.instance;
    final cached = await CachedNetworkImageProvider.defaultCacheManager
        .getFileFromCache(cacheKey);
    return cached != null;
  } catch (_) {
    // ignore: silent_catch, disk cache probing is optional and unavailable in headless tests
    return false;
  }
}

final remoteImageDiskCacheProbeProvider = Provider<RemoteImageDiskCacheProbe>(
  (_) => defaultRemoteImageDiskCacheProbe,
);

class RemoteImageSources {
  RemoteImageSources({
    required this.registry,
    required this.batch,
    required this.renewPhoto,
    required this.namespace,
    this.hasCachedFile,
    this.waitForBootstrap,
    this.shouldAwaitBootstrap,
  });

  static const int _maxKnownDiskCachedKeys = 2000;

  final SuppliedImageUrlRegistry registry;
  final BatchReadCoalescer batch;
  final Future<PinPhotoDto?> Function(String) renewPhoto;
  final String namespace;
  final RemoteImageDiskCacheProbe? hasCachedFile;
  final Future<bool> Function()? waitForBootstrap;
  final bool Function(RemoteImageReference image)? shouldAwaitBootstrap;
  final Set<String> _knownDiskCachedKeys = {};

  BatchReadKey _variantKey(RemoteImageReference image, int attempt) =>
      BatchReadKey(
        _variantKind(image.kind, small: attempt.isEven),
        _resourceId(image.kind, image.id, image.photoId),
      );

  void markDiskCached(String cacheKey) {
    if (_knownDiskCachedKeys.contains(cacheKey)) return;
    if (_knownDiskCachedKeys.length >= _maxKnownDiskCachedKeys) {
      _knownDiskCachedKeys.remove(_knownDiskCachedKeys.first);
    }
    _knownDiskCachedKeys.add(cacheKey);
  }

  void invalidate(RemoteImageReference image, int attempt, String url) {
    final key = _variantKey(image, attempt);
    registry.invalidate(key.kind, key.id, url);
    final object = Uri.parse(url).replace(query: '', fragment: '');
    final prefix = '$namespace:$object';
    _knownDiskCachedKeys.removeWhere((cachedKey) => cachedKey.startsWith(prefix));
  }

  RemoteImageSource? peekCachedSource(
    RemoteImageReference image, {
    required int attempt,
    String revision = '',
  }) {
    if (attempt >= 2) return null;
    final key = _variantKey(image, attempt);
    final supplied = attempt.isEven ? image.thumbnailUrl : image.imageUrl;
    final liveUrl =
        registry.lookup(key.kind, key.id) ??
        (supplied == null || isPresignedUrlExpired(supplied) ? null : supplied);
    if (liveUrl != null && liveUrl.isNotEmpty) {
      return _source(image, liveUrl, revision);
    }
    final objectUrl =
        registry.lookupObjectUrl(key.kind, key.id) ??
        (supplied != null && supplied.isNotEmpty ? supplied : null);
    if (objectUrl == null || objectUrl.isEmpty) return null;
    final candidate = _source(image, objectUrl, revision);
    return _knownDiskCachedKeys.contains(candidate.cacheKey) ? candidate : null;
  }

  Future<RemoteImageSource?> resolveLocalOnly(
    RemoteImageReference image, {
    required int attempt,
    String revision = '',
  }) async {
    if (attempt >= 2) return null;
    final key = _variantKey(image, attempt);
    final supplied = attempt.isEven ? image.thumbnailUrl : image.imageUrl;
    final liveUrl =
        registry.lookup(key.kind, key.id) ??
        (supplied == null || isPresignedUrlExpired(supplied) ? null : supplied);
    final objectUrl =
        liveUrl ??
        registry.lookupObjectUrl(key.kind, key.id) ??
        (supplied != null && supplied.isNotEmpty ? supplied : null);
    if (objectUrl == null || objectUrl.isEmpty) return null;
    final candidate = _source(image, objectUrl, revision);
    if (_knownDiskCachedKeys.contains(candidate.cacheKey)) {
      return candidate;
    }
    final probe = hasCachedFile;
    if (probe != null) {
      try {
        if (await probe(candidate.cacheKey)) {
          markDiskCached(candidate.cacheKey);
          return candidate;
        }
      } catch (error, stack) {
        reportFailure(FailureSite.imageCache, error, stack);
      }
    }
    return null;
  }

  FutureOr<RemoteImageSource?> resolve(
    RemoteImageReference image, {
    required int attempt,
    String revision = '',
  }) {
    final key = _variantKey(image, attempt);
    if (attempt < 2) {
      final supplied = attempt.isEven ? image.thumbnailUrl : image.imageUrl;
      final url =
          registry.lookup(key.kind, key.id) ??
          (supplied == null || isPresignedUrlExpired(supplied)
              ? null
              : supplied);
      if (url != null && url.isNotEmpty) return _source(image, url, revision);

      final objectUrl =
          registry.lookupObjectUrl(key.kind, key.id) ??
          (supplied != null && supplied.isNotEmpty ? supplied : null);
      if (objectUrl != null && objectUrl.isNotEmpty) {
        final candidate = _source(image, objectUrl, revision);
        if (_knownDiskCachedKeys.contains(candidate.cacheKey)) {
          return candidate;
        }
        final probe = hasCachedFile;
        if (probe != null) {
          return _resolveDiskOrRemote(
            image,
            key,
            attempt,
            revision,
            candidate,
            probe,
          );
        }
      }
    }
    return _resolveRemote(image, key, attempt, revision);
  }

  Future<RemoteImageSource?> _resolveDiskOrRemote(
    RemoteImageReference image,
    BatchReadKey key,
    int attempt,
    String revision,
    RemoteImageSource candidate,
    RemoteImageDiskCacheProbe probe,
  ) async {
    try {
      if (await probe(candidate.cacheKey)) {
        markDiskCached(candidate.cacheKey);
        return candidate;
      }
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
    }
    return await _resolveRemote(image, key, attempt, revision);
  }

  Future<RemoteImageSource?> _resolveRemote(
    RemoteImageReference image,
    BatchReadKey key,
    int attempt,
    String revision,
  ) async {
    if (attempt < 2 &&
        waitForBootstrap != null &&
        shouldAwaitBootstrap?.call(image) == true) {
      await waitForBootstrap!();
      final fromBootstrap = registry.lookup(key.kind, key.id);
      if (fromBootstrap != null && fromBootstrap.isNotEmpty) {
        return _source(image, fromBootstrap, revision);
      }
    }
    final String? url;
    if (image.kind == RemoteImageKind.pin) {
      final renewed = attempt < 2
          ? null
          : registry.lookup(key.kind, key.id, renewedOnly: true);
      if (renewed != null) return _source(image, renewed, revision);
      final removed = registry.pinRemoval(image.id);
      try {
        url = await _renewPinUrl(image, key, removed);
      } catch (_) {
        if (removed()) return null;
        rethrow;
      }
      if (removed()) return null;
    } else {
      url = await _batchUrl(key);
    }
    if (url == null || url.isEmpty) return null;
    return _source(image, url, revision);
  }

  Future<String?> _renewPinUrl(
    RemoteImageReference image,
    BatchReadKey key,
    bool Function() removed,
  ) async {
    final PinPhotoDto? photo;
    try {
      photo = await renewPhoto(image.photoId ?? image.id);
    } catch (error, stack) {
      if (removed() ||
          error is BatchReadDisposedException ||
          image.photoId != null) {
        rethrow;
      }
      try {
        return (await batch.readKey(key)).imageUrl;
      } catch (fallback) {
        if (fallback is BatchReadFailure && fallback.status != 404) rethrow;
        Error.throwWithStackTrace(error, stack);
      }
    }
    final url = key.kind == BatchReadKind.pinImageThumbnail
        ? photo?.imageThumbnail
        : photo?.image;
    if (removed() || image.photoId != null || url != null && url.isNotEmpty) {
      return url;
    }
    return await _batchUrl(key);
  }

  Future<String?> _batchUrl(BatchReadKey key) async {
    try {
      return (await batch.readKey(key)).imageUrl;
    } on BatchReadFailure catch (error) {
      if (error.status != 404) rethrow;
      return null;
    }
  }

  RemoteImageSource _source(
    RemoteImageReference image,
    String url,
    String revision,
  ) {
    final object = Uri.parse(url).replace(query: '', fragment: '');
    final plainPin =
        image.kind == RemoteImageKind.pin &&
        image.contentRevision.isEmpty &&
        revision.isEmpty;
    final revisions = plainPin ? '' : ':${image.contentRevision}:$revision';
    return RemoteImageSource(
      url: url,
      cacheKey: '$namespace:$object$revisions',
    );
  }
}

final imageSessionNamespaceProvider = Provider<String>((ref) {
  final session = watchSession(ref);
  return session.userId != null && session.refreshToken != null
      ? sha256
            .convert(
              utf8.encode('v2:${session.userId}:${session.refreshToken}'),
            )
            .toString()
      : const Uuid().v4();
});

final remoteImageSourcesProvider = Provider<RemoteImageSources>((ref) {
  final session = watchSession(ref);
  final seedCache = ref.watch(bootstrapSeedCacheProvider);
  return RemoteImageSources(
    registry: ref.watch(suppliedImageUrlRegistryProvider),
    batch: ref.watch(batchReadCoalescerProvider),
    renewPhoto: ref.watch(photoLibraryProvider).renew,
    namespace: ref.watch(imageSessionNamespaceProvider),
    hasCachedFile: ref.watch(remoteImageDiskCacheProbeProvider),
    waitForBootstrap: () => seedCache.waitForPendingBootstrap(),
    shouldAwaitBootstrap: (image) =>
        seedCache.isBootstrapping &&
        ((image.kind == RemoteImageKind.user &&
                session.userId != null &&
                image.id == session.userId) ||
            image.kind == RemoteImageKind.group ||
            image.kind == RemoteImageKind.groupPin),
  );
});

class ImageContentRevisions extends Notifier<Map<String, String>> {
  static const prefix = 'remote-image-revision:';
  SharedPreferences? _preferences;
  @override
  Map<String, String> build() {
    watchSession(ref);
    _preferences = null;
    try {
      _preferences = ref.watch(sharedPreferencesProvider);
    } catch (error, stack) {
      reportFailure(FailureSite.preferences, error, stack);
    }
    return {
      if (_preferences case final prefs?)
        for (final key in prefs.getKeys().where(
          (key) => key.startsWith(prefix),
        ))
          key.substring(prefix.length): prefs.getString(key) ?? '',
    };
  }

  Future<void> replace(String key) async {
    final revision = const Uuid().v4();
    state = {...state, key: revision};
    if (_preferences case final prefs?) {
      if (!await prefs.setString('$prefix$key', revision)) {
        throw StateError('Could not persist image content revision');
      }
    }
  }
}

final imageContentRevisionsProvider =
    NotifierProvider<ImageContentRevisions, Map<String, String>>(
      ImageContentRevisions.new,
    );

class RemoteImageRetrySignal extends Notifier<int> {
  @override
  int build() {
    watchSession(ref);
    return 0;
  }

  void trigger() => state++;
}

final remoteImageRetrySignalProvider =
    NotifierProvider<RemoteImageRetrySignal, int>(RemoteImageRetrySignal.new);

String imageRevisionKey(RemoteImageKind kind, String id) => '${kind.name}:$id';

final remoteImageSourceProvider = FutureProvider.autoDispose
    .family<RemoteImageSource?, ({RemoteImageReference image, int attempt})>((
      ref,
      request,
    ) {
      final revision = ref.watch(
        imageContentRevisionsProvider.select(
          (values) =>
              values[imageRevisionKey(request.image.kind, request.image.id)] ??
              '',
        ),
      );
      return ref
          .watch(remoteImageSourcesProvider)
          .resolve(request.image, attempt: request.attempt, revision: revision);
    }, retry: (_, _) => null);

final remoteImageMetadataProvider = StreamProvider.autoDispose
    .family<
      ({BatchReadKey key, int sequence}),
      ({RemoteImageKind kind, String id, String? photoId})
    >((ref, image) {
      final registry = ref.watch(remoteImageSourcesProvider).registry;
      var sequence = 0;
      return registry
          .watchKeys(_resourceId(image.kind, image.id, image.photoId), {
            _variantKind(image.kind, small: true),
            _variantKind(image.kind, small: false),
          })
          .map((key) => (key: key, sequence: ++sequence));
    });

ImageProvider<Object> remoteImageProvider(
  RemoteImageSource source, {
  int? cacheWidth,
}) => ResizeImage.resizeIfNeeded(
  cacheWidth,
  null,
  CachedNetworkImageProvider(source.url, cacheKey: source.cacheKey),
);

Future<void> replaceRemoteImage(
  Ref ref, {
  required RemoteImageKind kind,
  required String id,
  String? thumbnailUrl,
  String? imageUrl,
}) async {
  final registry = ref.read(suppliedImageUrlRegistryProvider);
  registry.register(_variantKind(kind, small: true), id, thumbnailUrl);
  registry.register(_variantKind(kind, small: false), id, imageUrl);
  await ref
      .read(imageContentRevisionsProvider.notifier)
      .replace(imageRevisionKey(kind, id));
}
