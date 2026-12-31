import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/widgets/custom_feed/data/feed_item_service.dart';
import 'package:buff_lisa/widgets/custom_feed/data/feed_snapshot.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:material_ui/material_ui.dart';

class CustomFeed extends ConsumerStatefulWidget {
  const CustomFeed({
    super.key,
    required this.pinProvider,
    this.index,
    this.entryId,
    this.scrollController,
    this.thumbnailsOnly = false,
    this.invisibleItemsThreshold = 3,
  });

  final ProviderListenable<AsyncValue<List<PinEntity>?>> pinProvider;
  final int? index;
  final String? entryId;
  final ScrollController? scrollController;
  final bool thumbnailsOnly;
  final int invisibleItemsThreshold;

  @override
  ConsumerState<CustomFeed> createState() => _CustomFeedState();
}

class _CustomFeedState extends ConsumerState<CustomFeed> {
  static const int _pageSize = 6;
  static const int _maxPrecachedKeys = 100;

  List<PinEntity> _pins = [];
  List<PinEntity>? _pendingSortedPins;
  ScrollPosition? _scrollPosition;
  String? _initialEntryId;
  final GlobalKey _initialItemKey = GlobalKey();
  late final PagingController<int, PinEntity> _pagingController;
  final Set<String> _precachedKeys = {};

  @override
  void initState() {
    super.initState();
    _pins = ref.read(widget.pinProvider).value ?? [];
    _initialEntryId =
        widget.entryId ??
        (widget.index != null && widget.index! < _pins.length
            ? _pins[widget.index!].entryId
            : null);
    final initialCount = widget.index != null
        ? (widget.index! + 1).clamp(0, _pins.length)
        : _pins.length.clamp(0, _pageSize);
    _pagingController = PagingController<int, PinEntity>(
      value: initialCount == 0
          ? null
          : PagingState(
              pages: [_pins.take(initialCount).toList()],
              keys: const [0],
              hasNextPage: initialCount < _pins.length,
            ),
      getNextPageKey: (state) {
        final count = state.items.length;
        if (!state.hasFetched) return 0;
        return count < _pins.length ? count : null;
      },
      fetchPage: _fetchPage,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final latest = ref.read(widget.pinProvider).value;
      if (latest != null && _pins.isEmpty && latest.isNotEmpty) {
        _pins = latest;
      }
      _initialEntryId =
          widget.entryId ??
          (widget.index != null && widget.index! < _pins.length
              ? _pins[widget.index!].entryId
              : null);
      if (widget.index != null) {
        _scrollToInitialItem();
      } else if (initialCount == 0) {
        _pagingController.refresh();
      } else {
        _prefetchPinsMetadata(_pins.take(initialCount).toList(growable: false));
        _prefetchNextPageMetadata(initialCount, _pageSize);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _scrollPosition)) return;
    _scrollPosition?.removeListener(_restoreSortedOrderAtTop);
    _scrollPosition = position;
    _scrollPosition?.addListener(_restoreSortedOrderAtTop);
  }

  bool get _atTop {
    final position = _scrollPosition;
    return position == null ||
        !position.hasPixels ||
        !position.hasContentDimensions ||
        position.pixels <= position.minScrollExtent + 0.5;
  }

  void _restoreSortedOrderAtTop() {
    final pending = _pendingSortedPins;
    if (pending == null || !_atTop || !mounted) return;
    _pendingSortedPins = null;
    if (_samePinList(_pins, pending)) return;
    _pins = pending;
    _updatePagingSnapshot();
  }

  void _updatePagingSnapshot() {
    final currentItems = _pagingController.value.items;
    final loaded = currentItems.length;
    if (loaded == 0) {
      _pagingController.refresh();
    } else {
      final count = loaded.clamp(0, _pins.length);
      final nextItems = _pins.take(count).toList();
      final nextHasNextPage = count < _pins.length;
      if (_pagingController.value.hasNextPage == nextHasNextPage &&
          _samePinList(currentItems, nextItems)) {
        return;
      }
      _pagingController.cancel();
      _pagingController.value = PagingState(
        pages: [nextItems],
        keys: const [0],
        hasNextPage: nextHasNextPage,
      );
    }
  }

  bool _samePinList(List<PinEntity> a, List<PinEntity> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.entryId != right.entryId ||
          left.pinId != right.pinId ||
          left.photoId != right.photoId ||
          left.photoUrl != right.photoUrl ||
          left.photoThumbnailUrl != right.photoThumbnailUrl ||
          left.imageBlurhash != right.imageBlurhash ||
          left.title != right.title ||
          left.description != right.description ||
          left.creationDate != right.creationDate ||
          left.creator != right.creator ||
          left.contributorUsername != right.contributorUsername ||
          left.isGone != right.isGone ||
          left.isHidden != right.isHidden) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_restoreSortedOrderAtTop);
    _pagingController.dispose();
    super.dispose();
  }

  void _scrollToInitialItem() {
    final targetContext = _initialItemKey.currentContext;
    if (targetContext != null) {
      Scrollable.ensureVisible(targetContext);
      return;
    }

    final controller = widget.scrollController;
    if (controller == null || !controller.hasClients) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final cardWidth = (screenWidth - 32).clamp(0.0, 480.0);
    final estimatedItemExtent = cardWidth * 4 / 3 + 90;
    final estimatedOffset = estimatedItemExtent * widget.index!;
    controller.jumpTo(
      estimatedOffset.clamp(0.0, controller.position.maxScrollExtent),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _initialItemKey.currentContext;
      if (context != null) {
        Scrollable.ensureVisible(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(widget.pinProvider, (previous, next) {
      if (!next.hasValue || next.isLoading || next.hasError) return;
      final incoming = next.value ?? <PinEntity>[];
      final loaded = _pagingController.value.items.length;
      final List<PinEntity> nextPins;
      if (widget.index == null && widget.entryId == null && _atTop) {
        _pendingSortedPins = null;
        nextPins = List.of(incoming);
      } else {
        _pendingSortedPins = widget.index == null && widget.entryId == null
            ? List.of(incoming)
            : null;
        nextPins = reconcileFeedEntries(_pins, incoming, loaded);
      }
      if (_samePinList(_pins, nextPins) && _pagingController.value.hasFetched) {
        return;
      }
      _pins = nextPins;
      _updatePagingSnapshot();
    });
    final pinStatus = ref.watch(
      widget.pinProvider.select(
        (value) => (
          hasValue: value.hasValue,
          hasError: value.hasError,
          error: value.hasValue ? null : value.error,
        ),
      ),
    );
    if (!pinStatus.hasValue && !pinStatus.hasError) {
      return const SliverToBoxAdapter(child: _FeedPlaceholder());
    }
    if (!pinStatus.hasValue && pinStatus.hasError) {
      return PagedSliverList<int, PinEntity>(
        state: PagingState(error: pinStatus.error),
        fetchNextPage: () => _pagingController.refresh(),
        builderDelegate: PagedChildBuilderDelegate<PinEntity>(
          itemBuilder: (context, item, index) => const SizedBox.shrink(),
        ),
      );
    }
    final useTwoColumns =
        widget.index == null &&
        widget.entryId == null &&
        MediaQuery.sizeOf(context).width >= 900;
    return PagingListener<int, PinEntity>(
      controller: _pagingController,
      builder: (context, state, fetchNextPage) {
        if (!useTwoColumns) {
          return PagedSliverList<int, PinEntity>(
            state: state,
            fetchNextPage: fetchNextPage,
            addAutomaticKeepAlives: false,
            builderDelegate: PagedChildBuilderDelegate<PinEntity>(
              animateTransitions: true,
              firstPageProgressIndicatorBuilder: (_) =>
                  const _FeedPlaceholder(),
              newPageProgressIndicatorBuilder: (_) => const _FeedPlaceholder(),
              invisibleItemsThreshold: widget.invisibleItemsThreshold,
              itemBuilder: (context, item, index) => ProviderScope(
                key: item.entryId == _initialEntryId
                    ? _initialItemKey
                    : ValueKey(item.entryId),
                overrides: [feedItemProvider.overrideWithValue(item)],
                child: FeedCard(thumbnailsOnly: widget.thumbnailsOnly),
              ),
            ),
          );
        }
        return SliverLayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.crossAxisExtent;
            final sidePadding = ((availableWidth - 1008.0) / 2).clamp(
              16.0,
              double.infinity,
            );
            final gridWidth = availableWidth - sidePadding * 2;
            final columnWidth = (gridWidth - 16.0) / 2;
            final imageWidth = columnWidth.clamp(160.0, 520.0);
            final imageHeight = (imageWidth * 1.0).clamp(260.0, 440.0);
            final tileHeight = imageHeight + 78.0;
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(sidePadding, 8, sidePadding, 16),
              sliver: PagedSliverGrid<int, PinEntity>(
                state: state,
                fetchNextPage: fetchNextPage,
                addAutomaticKeepAlives: false,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  mainAxisExtent: tileHeight,
                ),
                builderDelegate: PagedChildBuilderDelegate<PinEntity>(
                  animateTransitions: true,
                  firstPageProgressIndicatorBuilder: (_) =>
                      const _FeedPlaceholder(),
                  newPageProgressIndicatorBuilder: (_) =>
                      const _FeedPlaceholder(),
                  invisibleItemsThreshold: widget.invisibleItemsThreshold,
                  itemBuilder: (context, item, index) => ProviderScope(
                    key: item.entryId == _initialEntryId
                        ? _initialItemKey
                        : ValueKey(item.entryId),
                    overrides: [feedItemProvider.overrideWithValue(item)],
                    child: FeedCard(
                      thumbnailsOnly: widget.thumbnailsOnly,
                      inGrid: true,
                      gridImageHeight: imageHeight,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<List<PinEntity>> _fetchPage(
    int pageKey, {
    int pageSize = _pageSize,
  }) async {
    int end;
    if (pageKey + pageSize > _pins.length) {
      end = _pins.length;
    } else {
      end = pageKey + pageSize;
    }
    final idList = _pins.getRange(pageKey, end).toList();
    if (idList.isEmpty) return idList;
    _prefetchPinsMetadata(idList);
    _prefetchNextPageMetadata(end, pageSize);
    return idList;
  }

  void _prefetchNextPageMetadata(int start, int pageSize) {
    final end = (start + pageSize).clamp(0, _pins.length);
    if (start >= end) return;
    final pins = _pins.getRange(start, end).toList(growable: false);
    _prefetchPinsMetadata(pins);
  }

  int _targetImageCacheWidth({required bool thumbnail}) {
    final media = MediaQuery.maybeOf(context);
    final screenWidth = media?.size.width ?? 400.0;
    final dpr = media?.devicePixelRatio ?? 2.0;
    final useTwoColumns =
        widget.index == null && widget.entryId == null && screenWidth >= 900;
    final logicalWidth = useTwoColumns
        ? ((screenWidth -
                  (((screenWidth - 1008.0) / 2).clamp(16.0, double.infinity)) *
                      2 -
                  16.0) /
              2)
        : (screenWidth - 32.0).clamp(0.0, 520.0);
    final maximum = thumbnail ? 720 : 2160;
    return (logicalWidth * dpr).ceil().clamp(1, maximum);
  }

  void _precacheSource(RemoteImageSource? source, int cacheWidth) {
    if (!mounted || source == null) return;
    final key = '${source.cacheKey}:$cacheWidth';
    if (!_precachedKeys.add(key)) return;
    if (_precachedKeys.length > _maxPrecachedKeys) {
      _precachedKeys.remove(_precachedKeys.first);
    }
    unawaited(
      precacheImage(
        remoteImageProvider(source, cacheWidth: cacheWidth),
        context,
        onError: (Object error, StackTrace? stack) {
          reportFailure(
            FailureSite.feedPrefetch,
            error,
            stack ?? StackTrace.current,
          );
        },
      ),
    );
  }

  void _resolveAndPrecache(
    RemoteImageSources sources,
    RemoteImageReference reference, {
    required int attempt,
    required int cacheWidth,
    bool precache = true,
  }) {
    try {
      final result = sources.resolve(reference, attempt: attempt);
      if (result is Future<RemoteImageSource?>) {
        unawaited(
          result.then(
            (source) {
              if (precache) _precacheSource(source, cacheWidth);
            },
            onError: (Object error, StackTrace stack) {
              reportFailure(FailureSite.feedPrefetch, error, stack);
            },
          ),
        );
      } else if (precache) {
        _precacheSource(result, cacheWidth);
      }
    } catch (error, stack) {
      reportFailure(FailureSite.feedPrefetch, error, stack);
    }
  }

  void _prefetchPinsMetadata(List<PinEntity> pins) {
    RemoteImageSources? sources;
    try {
      sources = ref.read(remoteImageSourcesProvider);
    } catch (error, stack) {
      reportFailure(FailureSite.feedPrefetch, error, stack);
    }
    final thumbCacheWidth = _targetImageCacheWidth(thumbnail: true);
    final fullCacheWidth = _targetImageCacheWidth(thumbnail: false);
    final avatarCacheWidth =
        (24.0 * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0))
            .ceil()
            .clamp(1, 128);
    for (final pin in pins) {
      final isSynced = pin.lastSynced != null;
      if (sources != null) {
        if (isSynced) {
          final pinRef = RemoteImageReference(
            kind: RemoteImageKind.pin,
            id: pin.pinId,
            photoId: pin.photoId,
            thumbnailUrl: pin.photoThumbnailUrl,
            imageUrl: pin.photoUrl,
          );
          if (widget.thumbnailsOnly) {
            _resolveAndPrecache(
              sources,
              pinRef,
              attempt: 0,
              cacheWidth: thumbCacheWidth,
            );
          } else {
            _resolveAndPrecache(
              sources,
              pinRef,
              attempt: 1,
              cacheWidth: fullCacheWidth,
            );
            _resolveAndPrecache(
              sources,
              pinRef,
              attempt: 0,
              cacheWidth: thumbCacheWidth,
              precache: false,
            );
          }
        }
        if (pin.creator.isNotEmpty) {
          _resolveAndPrecache(
            sources,
            RemoteImageReference(kind: RemoteImageKind.user, id: pin.creator),
            attempt: 0,
            cacheWidth: avatarCacheWidth,
          );
        }
      }
      if (pin.creator.isNotEmpty) ref.read(userServiceProvider(pin.creator));
      if (isSynced) ref.read(likeServiceProvider(pin.entryId));
    }
  }
}

class _FeedPlaceholder extends StatelessWidget {
  const _FeedPlaceholder();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Semantics(
      label: 'Loading pins',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: ColoredBox(color: color),
          ),
        ),
      ),
    );
  }
}
