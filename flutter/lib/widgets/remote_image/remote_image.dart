import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/pin_image_placeholder.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cached_network_image_platform_interface/cached_network_image_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

const _maxPinnedImageStreamsNative = 120;
const _maxPinnedImageStreamsWeb = 48;

int get _maxPinnedImageStreams =>
    kIsWeb ? _maxPinnedImageStreamsWeb : _maxPinnedImageStreamsNative;

class _PinnedImageStream {
  _PinnedImageStream(this.stream, this.listener);
  final ImageStream stream;
  final ImageStreamListener listener;

  void release() => stream.removeListener(listener);
}

final LinkedHashMap<Object, _PinnedImageStream> _pinnedImageStreams =
    LinkedHashMap<Object, _PinnedImageStream>();

void _disposePinnedImageInfo(ImageInfo info, bool synchronousCall) {
  info.dispose();
}

void _prunePinnedImageStreams() {
  if (_pinnedImageStreams.isEmpty) return;
  final cache = PaintingBinding.instance.imageCache;
  if (cache.currentSize == 0 || cache.maximumSize <= 0) {
    clearPinnedRemoteImages();
    return;
  }
  final limit = math.min(_maxPinnedImageStreams, cache.maximumSize);
  if (_pinnedImageStreams.length < limit) return;
  final staleKeys = <Object>[];
  for (final key in _pinnedImageStreams.keys) {
    if (!cache.statusForKey(key).keepAlive) {
      staleKeys.add(key);
    }
  }
  for (final key in staleKeys) {
    _pinnedImageStreams.remove(key)?.release();
  }
  while (_pinnedImageStreams.length > limit) {
    final oldestKey = _pinnedImageStreams.keys.first;
    _pinnedImageStreams.remove(oldestKey)?.release();
  }
}

void _pinDecodedImageStream(ImageProvider<Object> provider) {
  _prunePinnedImageStreams();
  final cache = PaintingBinding.instance.imageCache;
  final limit = math.min(_maxPinnedImageStreams, cache.maximumSize);
  if (limit <= 0) return;

  void pinForKey(Object key) {
    if (!cache.statusForKey(key).keepAlive) return;
    final existing = _pinnedImageStreams.remove(key);
    if (existing != null) {
      _pinnedImageStreams[key] = existing;
      return;
    }
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      _disposePinnedImageInfo,
      onError: (_, _) {
        if (_pinnedImageStreams[key]?.listener == listener) {
          _pinnedImageStreams.remove(key)?.release();
        }
      },
    );
    stream.addListener(listener);
    _pinnedImageStreams[key] = _PinnedImageStream(stream, listener);
    while (_pinnedImageStreams.length > limit) {
      final oldestKey = _pinnedImageStreams.keys.first;
      _pinnedImageStreams.remove(oldestKey)?.release();
    }
  }

  final keyFuture = provider.obtainKey(ImageConfiguration.empty);
  if (keyFuture is SynchronousFuture<Object>) {
    keyFuture.then(pinForKey);
  } else {
    keyFuture.then(
      pinForKey,
      onError: (Object error, StackTrace stack) {
        reportFailure(FailureSite.remoteImage, error, stack);
      },
    );
  }
}

void clearPinnedRemoteImages() {
  final entries = _pinnedImageStreams.values.toList(growable: false);
  _pinnedImageStreams.clear();
  for (final entry in entries) {
    entry.release();
  }
}

@visibleForTesting
int get pinnedRemoteImageCount => _pinnedImageStreams.length;

String? _urlObjectPath(String? url) {
  if (url == null || url.isEmpty) return null;
  final parsed = Uri.tryParse(url);
  if (parsed == null) return url;
  return parsed.replace(query: '', fragment: '').toString();
}

bool _sameImageObject(RemoteImageReference a, RemoteImageReference b) =>
    a.kind == b.kind &&
    a.id == b.id &&
    a.photoId == b.photoId &&
    a.contentRevision == b.contentRevision &&
    _urlObjectPath(a.thumbnailUrl) == _urlObjectPath(b.thumbnailUrl) &&
    _urlObjectPath(a.imageUrl) == _urlObjectPath(b.imageUrl);

bool _isSmallKind(BatchReadKind kind) =>
    kind == BatchReadKind.pinImageThumbnail ||
    kind == BatchReadKind.userImageSmall ||
    kind == BatchReadKind.groupImageSmall;

class RemoteImage extends ConsumerWidget {
  const RemoteImage({
    super.key,
    required this.image,
    this.policy = RemoteImagePolicy.thumbnail,
    this.blurhash,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.topCenter,
    this.placeholder,
    this.errorWidget,
  });
  final RemoteImageReference image;
  final RemoteImagePolicy policy;
  final String? blurhash;
  final BoxFit fit;
  final Alignment alignment;
  final Widget? placeholder;
  final Widget? errorWidget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final namespace = ref.watch(imageSessionNamespaceProvider);
    return _RemoteImageContent(
      key: ValueKey((namespace, image.kind, image.id, image.photoId, policy)),
      widget: this,
    );
  }
}

class _RemoteImageContent extends ConsumerStatefulWidget {
  const _RemoteImageContent({super.key, required this.widget});
  final RemoteImage widget;
  @override
  ConsumerState<_RemoteImageContent> createState() =>
      _RemoteImageContentState();
}

class _RemoteImageContentState extends ConsumerState<_RemoteImageContent> {
  bool _fullReady = false;
  bool _previewReleased = false;
  bool _previewReady = false;
  bool _previewFailed = false;
  bool _fullFailed = false;
  String? _previewObjectPath;
  String? _fullObjectPath;
  int _previewGeneration = 0;
  int _fullGeneration = 0;
  RemoteImage get image => widget.widget;

  @override
  void didUpdateWidget(covariant _RemoteImageContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.widget.image != image.image) {
      if (!_sameImageObject(oldWidget.widget.image, image.image)) {
        _previewReady = false;
        _fullReady = false;
      }
      _previewFailed = _fullFailed = false;
    }
  }

  void _invalidateAttempts({required bool preview, required bool full}) {
    final reference = image.image;
    for (var attempt = 0; attempt <= 3; attempt++) {
      final isEvenAttempt = attempt.isEven;
      if (image.policy == RemoteImagePolicy.previewThenFull) {
        if (isEvenAttempt && !preview) continue;
        if (!isEvenAttempt && !full) continue;
      }
      ref.invalidate(
        remoteImageSourceProvider((image: reference, attempt: attempt)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reference = image.image;
    ref.listen(remoteImageRetrySignalProvider, (_, _) {
      final retryPreview = _previewFailed && !_previewReady;
      final retryFull =
          image.policy == RemoteImagePolicy.previewThenFull &&
          _fullFailed &&
          !_fullReady;
      if (!retryPreview && !retryFull) return;
      _invalidateAttempts(preview: retryPreview, full: retryFull);
      setState(() {
        if (retryPreview) {
          _previewGeneration++;
          _previewFailed = false;
        }
        if (retryFull) {
          _fullGeneration++;
          _fullFailed = false;
        }
      });
    });
    ref.listen(
      remoteImageMetadataProvider((
        kind: reference.kind,
        id: reference.id,
        photoId: reference.photoId,
      )),
      (_, next) {
        if (!next.hasValue) return;
        final key = next.value!.key;
        final registry = ref.read(remoteImageSourcesProvider).registry;
        final nextUrl = registry.lookup(key.kind, key.id);
        if (nextUrl == null) return;
        final nextObject = _urlObjectPath(nextUrl);
        final isSmall = _isSmallKind(key.kind);

        if (image.policy == RemoteImagePolicy.thumbnail) {
          if (_previewReady &&
              !_previewFailed &&
              _previewObjectPath != null &&
              _previewObjectPath == nextObject) {
            return;
          }
        } else if (isSmall) {
          if (_previewReleased && _fullReady && !_fullFailed) return;
          if (_previewReady &&
              !_previewFailed &&
              _previewObjectPath != null &&
              _previewObjectPath == nextObject) {
            return;
          }
        } else {
          if (_fullReady &&
              !_fullFailed &&
              _fullObjectPath != null &&
              _fullObjectPath == nextObject) {
            return;
          }
        }

        final invalidatePreview =
            image.policy == RemoteImagePolicy.thumbnail || isSmall;
        final invalidateFull =
            image.policy == RemoteImagePolicy.thumbnail || !isSmall;
        _invalidateAttempts(preview: invalidatePreview, full: invalidateFull);
        setState(() {
          if (invalidatePreview) {
            _previewGeneration++;
            _previewFailed = false;
            if (_previewObjectPath != nextObject) _previewReady = false;
          }
          if (invalidateFull) {
            _fullGeneration++;
            _fullFailed = false;
            if (_fullObjectPath != nextObject) _fullReady = false;
          }
        });
      },
    );
    final placeholder =
        image.placeholder ??
        (image.policy == RemoteImagePolicy.previewThenFull &&
                image.blurhash == null
            ? ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
              )
            : PinImagePlaceholder(blurhash: image.blurhash));
    final error =
        image.errorWidget ??
        Stack(
          fit: StackFit.expand,
          children: [
            placeholder,
            const Center(child: Icon(Icons.image_not_supported_outlined)),
          ],
        );
    if (image.policy == RemoteImagePolicy.thumbnail) {
      return _RemoteImageStage(
        retryGeneration: _previewGeneration,
        image: image,
        initialAttempt: 0,
        step: 1,
        placeholder: placeholder,
        errorWidget: error,
        onReady: (objectPath) {
          _previewObjectPath = objectPath;
          _previewReady = true;
          _previewFailed = false;
        },
        onFailed: () => setState(() => _previewFailed = true),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_fullReady && !_previewReady && !_fullFailed) {
          RemoteImageSources? sources;
          try {
            if (ref.read(remoteImageSourcesProvider.exists)) {
              sources = ref.read(remoteImageSourcesProvider);
            }
          } catch (_) {
            // ignore: silent_catch, fast-path cache check is optional when sources provider is unavailable
            sources = null;
          }
          if (sources != null) {
            final revision =
                ref.read(imageContentRevisionsProvider)[imageRevisionKey(
                  reference.kind,
                  reference.id,
                )] ??
                '';
            final fullSource = sources.peekCachedSource(
              reference,
              attempt: 1,
              revision: revision,
            );
            if (fullSource != null) {
              final width = constraints.maxWidth;
              final cacheWidth = width.isFinite
                  ? (width * MediaQuery.devicePixelRatioOf(context))
                        .ceil()
                        .clamp(1, 2160)
                  : 2160;
              final provider = remoteImageProvider(
                fullSource,
                cacheWidth: cacheWidth,
              );
              final keyFuture = provider.obtainKey(ImageConfiguration.empty);
              if (keyFuture is SynchronousFuture<Object>) {
                var cachedInMemory = false;
                keyFuture.then((key) {
                  cachedInMemory = PaintingBinding.instance.imageCache
                      .statusForKey(key)
                      .keepAlive;
                });
                if (cachedInMemory) {
                  _fullObjectPath = _urlObjectPath(fullSource.url);
                  _fullReady = true;
                  _previewReleased = true;
                }
              }
            }
          }
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            placeholder,
            if (!_previewReleased)
              _RemoteImageStage(
                key: const ValueKey('preview'),
                retryGeneration: _previewGeneration,
                image: image,
                initialAttempt: 0,
                step: 2,
                placeholder: const SizedBox.expand(),
                errorWidget: const SizedBox.expand(),
                onReady: (objectPath) {
                  _previewObjectPath = objectPath;
                  if (!_previewReady || _previewFailed) {
                    setState(() {
                      _previewReady = true;
                      _previewFailed = false;
                    });
                  }
                },
                onFailed: () => setState(() => _previewFailed = true),
              ),
            AnimatedOpacity(
              opacity: _fullReady ? 1 : 0,
              duration:
                  _previewReleased || MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              onEnd: () {
                if (!_fullReady || _previewReleased) return;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _fullReady && !_previewReleased) {
                    setState(() => _previewReleased = true);
                  }
                });
              },
              child: _RemoteImageStage(
                key: const ValueKey('full'),
                retryGeneration: _fullGeneration,
                image: image,
                initialAttempt: 1,
                step: 2,
                fadeInDuration: Duration.zero,
                placeholder: const SizedBox.expand(),
                errorWidget: const SizedBox.expand(),
                onReady: (objectPath) {
                  _fullObjectPath = objectPath;
                  if (!_fullReady || _fullFailed) {
                    setState(() {
                      _fullReady = true;
                      _fullFailed = false;
                    });
                  }
                },
                onFailed: () => setState(() => _fullFailed = true),
              ),
            ),
            if (_previewFailed && _fullFailed && !_previewReady && !_fullReady)
              error,
          ],
        );
      },
    );
  }
}

class _RemoteImageStage extends ConsumerStatefulWidget {
  const _RemoteImageStage({
    super.key,
    required this.image,
    required this.initialAttempt,
    required this.step,
    required this.placeholder,
    required this.errorWidget,
    this.onReady,
    this.onFailed,
    this.retryGeneration = 0,
    this.fadeInDuration = const Duration(milliseconds: 320),
  });
  final RemoteImage image;
  final int initialAttempt;
  final int step;
  final Widget placeholder;
  final Widget errorWidget;
  final ValueChanged<String?>? onReady;
  final VoidCallback? onFailed;
  final Duration fadeInDuration;
  final int retryGeneration;
  @override
  ConsumerState<_RemoteImageStage> createState() => _RemoteImageStageState();
}

class _RemoteImageStageState extends ConsumerState<_RemoteImageStage> {
  late int _attempt = widget.initialAttempt;
  late bool Function() _removed;
  bool _scheduled = false;
  bool _reportedReady = false;
  bool _reportedFailed = false;
  int _generation = 0;
  int _loadGeneration = 0;
  ImageProvider<Object>? _retainedProvider;
  ImageProvider<Object>? _transitionBackdrop;
  String? _activeCacheKey;
  RemoteImageSource? _displayedSource;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _removed = _watchRemoval();
  }

  bool Function() _watchRemoval() {
    final image = widget.image.image;
    return image.kind == RemoteImageKind.pin
        ? ref.read(suppliedImageUrlRegistryProvider).pinRemoval(image.id)
        : () => false;
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _RemoteImageStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.image != widget.image.image ||
        oldWidget.retryGeneration != widget.retryGeneration) {
      final signatureOnly =
          oldWidget.retryGeneration == widget.retryGeneration &&
          _sameImageObject(oldWidget.image.image, widget.image.image);
      if (signatureOnly && _reportedReady && !_reportedFailed && !_scheduled) {
        return;
      }
      _retryTimer?.cancel();
      _retryTimer = null;
      if (_scheduled || _reportedFailed || _attempt != widget.initialAttempt) {
        _loadGeneration++;
        _activeCacheKey = null;
      }
      _attempt = widget.initialAttempt;
      _removed = _watchRemoval();
      _scheduled = _reportedReady = _reportedFailed = false;
      _generation++;
    }
  }

  void _afterFrame(VoidCallback action) {
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation) action();
    });
  }

  void _evictFailedProvider(RemoteImageSource? source, int? cacheWidth) {
    if (source == null) return;
    final provider = remoteImageProvider(source, cacheWidth: cacheWidth);
    final cache = PaintingBinding.instance.imageCache;
    void evictForKey(Object key) {
      if (cache.statusForKey(key).keepAlive) return;
      _pinnedImageStreams.remove(key)?.release();
      cache.evict(key);
    }

    final keyFuture = provider.obtainKey(ImageConfiguration.empty);
    if (keyFuture is SynchronousFuture<Object>) {
      keyFuture.then(evictForKey);
    } else {
      keyFuture.then(
        evictForKey,
        onError: (Object error, StackTrace stack) {
          reportFailure(FailureSite.remoteImage, error, stack);
        },
      );
    }
  }

  Widget _failed({
    RemoteImageSource? failedSource,
    int? cacheWidth,
    bool backoff = false,
  }) {
    if (!_removed() && _attempt + widget.step <= 3) {
      if (!_scheduled) {
        _scheduled = true;
        final generation = _generation;
        final delay = backoff
            ? Duration(milliseconds: 150 * (_attempt + 1))
            : Duration.zero;
        void advance() {
          if (!mounted || generation != _generation) return;
          _retryTimer = null;
          if (_removed()) {
            setState(() => _scheduled = false);
            return;
          }
          _evictFailedProvider(failedSource, cacheWidth);
          setState(() {
            _attempt += widget.step;
            _scheduled = false;
            _loadGeneration++;
            _activeCacheKey = null;
          });
        }

        _afterFrame(() {
          if (delay == Duration.zero) {
            advance();
          } else {
            _retryTimer?.cancel();
            _retryTimer = Timer(delay, advance);
          }
        });
      }
      return _retainedImage() ?? widget.placeholder;
    }
    if (!_reportedFailed) {
      _reportedFailed = true;
      _afterFrame(() {
        _evictFailedProvider(failedSource, cacheWidth);
        widget.onFailed?.call();
      });
    }
    return _retainedImage() ?? widget.errorWidget;
  }

  Widget? _retainedImage() =>
      _retainedProvider == null ? null : _providerImage(_retainedProvider!);

  Widget _providerImage(ImageProvider<Object> provider) => Image(
    image: provider,
    fit: widget.image.fit,
    alignment: widget.image.alignment,
    gaplessPlayback: true,
  );

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    ref.listen(
      suppliedImageUrlRegistryProvider,
      (_, _) => _removed = _watchRemoval(),
    );
    final state = ref.watch(
      remoteImageSourceProvider((image: image.image, attempt: _attempt)),
    );
    return LayoutBuilder(
      builder: (context, constraints) => state.when(
        loading: () => _displayedSource == null
            ? widget.placeholder
            : _networkImage(context, constraints, _displayedSource!),
        error: (_, _) => _failed(backoff: true),
        data: (source) {
          if (source == null) return _failed();
          return _networkImage(context, constraints, source);
        },
      ),
    );
  }

  Widget _networkImage(
    BuildContext context,
    BoxConstraints constraints,
    RemoteImageSource source,
  ) {
    final imageCache = PaintingBinding.instance.imageCache;
    if (_pinnedImageStreams.isNotEmpty &&
        (imageCache.currentSize == 0 || imageCache.maximumSize <= 0)) {
      clearPinnedRemoteImages();
    }
    final image = widget.image;
    if (_activeCacheKey != source.cacheKey) {
      _transitionBackdrop = _retainedProvider;
      _activeCacheKey = source.cacheKey;
    }
    final backdrop = _transitionBackdrop == null
        ? widget.placeholder
        : _providerImage(_transitionBackdrop!);
    final width = constraints.maxWidth;
    final maximum = image.policy == RemoteImagePolicy.thumbnail ? 720 : 2160;
    final cacheWidth = width.isFinite
        ? (width * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
            1,
            maximum,
          )
        : maximum;
    return CachedNetworkImage(
      key: ValueKey(_loadGeneration),
      imageUrl: source.url,
      cacheKey: source.cacheKey,
      imageRenderMethodForWeb: ImageRenderMethodForWeb.HttpGet,
      fit: image.fit,
      alignment: image.alignment,
      memCacheWidth: cacheWidth,
      fadeInDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : widget.fadeInDuration,
      fadeOutDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : widget.fadeInDuration,
      fadeOutCurve: Curves.easeOutCubic,
      fadeInCurve: Curves.easeOutCubic,
      useOldImageOnUrlChange: _retainedProvider != null,
      placeholder: (_, _) => backdrop,
      imageBuilder: (context, provider) {
        final resized = provider is ResizeImage
            ? provider
            : ResizeImage.resizeIfNeeded(cacheWidth, null, provider);
        if (_retainedProvider != resized) {
          _pinDecodedImageStream(resized);
          ref.read(remoteImageSourcesProvider).markDiskCached(source.cacheKey);
        }
        _retainedProvider = resized;
        _displayedSource = source;
        final readyObject = _urlObjectPath(source.url);
        if (!_reportedReady) {
          _reportedReady = true;
          _afterFrame(() => widget.onReady?.call(readyObject));
        }
        return Image(
          image: resized,
          fit: image.fit,
          alignment: image.alignment,
          gaplessPlayback: true,
        );
      },
      errorWidget: (_, _, _) {
        ref
            .read(remoteImageSourcesProvider)
            .invalidate(image.image, _attempt, source.url);
        return _failed(failedSource: source, cacheWidth: cacheWidth);
      },
    );
  }
}
