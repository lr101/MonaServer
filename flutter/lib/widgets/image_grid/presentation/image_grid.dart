import 'dart:async';

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/features/pin/data/pin_entries.dart';
import 'package:buff_lisa/widgets/image_grid/presentation/square_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class ImageGrid extends ConsumerStatefulWidget {
  const ImageGrid({
    super.key,
    required this.pinProvider,
    this.scope,
    this.header,
  });

  final ProviderListenable<AsyncValue<List<PinEntity>?>> pinProvider;

  /// Gallery to refresh and to page through while scrolling.
  final PhotoScope? scope;
  final Widget? header;

  @override
  ConsumerState<ImageGrid> createState() => _ImageGridState();
}

class _ImageGridState extends ConsumerState<ImageGrid> {
  static const int _columns = 3;
  static const double _spacing = 6;
  List<PinEntity> _images = const [];
  Map<String, int> _indexByEntryId = const {};
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Tiles left below the viewport when the next page is requested.
  static const int _loadMoreThreshold = 24;

  Future<void> _refresh(PhotoScope scope) =>
      ref.read(photoLibraryProvider).refreshGallery(scope);

  void _requestMore() {
    final scope = widget.scope;
    if (scope == null || !_hasMore || _loadingMore) return;
    _loadingMore = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final loaded = await ref
          .read(photoLibraryProvider)
          .loadMoreGallery(scope);
      _loadingMore = false;
      // Rebuild so the visible tiles can ask again, for example when every
      // photo on the new page is hidden.
      if (loaded && mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope;
    final onRefresh = scope == null ? null : () => _refresh(scope);
    final state = ref.watch(widget.pinProvider);
    _hasMore =
        scope != null &&
        ref.watch(
          galleryStatusProvider(scope)
              .select((gallery) => gallery.value?.hasMore ?? false),
        );
    if (state.hasValue) {
      final nextImages = state.value ?? const <PinEntity>[];
      if (!identical(_images, nextImages)) {
        _images = nextImages;
        _indexByEntryId = {
          for (var i = 0; i < _images.length; i++) _images[i].entryId: i,
        };
      }
    }

    if (_images.isEmpty) {
      if (!state.hasError) _requestMore();
      final emptyBody = Center(
        child: state.hasError
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Unable to load images'),
                  if (onRefresh != null)
                    TextButton(
                      onPressed: onRefresh,
                      child: const Text('Retry'),
                    ),
                ],
              )
            : state.isLoading || _hasMore
            ? const CircularProgressIndicator()
            : const Text('No images found'),
      );
      if (widget.header == null) return emptyBody;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.header!,
          Expanded(child: emptyBody),
        ],
      );
    }

    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.paddingOf(context);
        final columns = constraints.maxWidth >= 680 ? 4 : _columns;
        const horizontalInset = 16.0;
        final gridPadding = EdgeInsets.fromLTRB(
          padding.left + horizontalInset,
          10,
          padding.right + horizontalInset,
          padding.bottom + 20,
        );
        final contentWidth = (constraints.maxWidth - gridPadding.horizontal)
            .clamp(1.0, double.infinity);
        final tileWidth = (contentWidth - _spacing * (columns - 1)) / columns;
        final delegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: _spacing,
          mainAxisSpacing: _spacing,
        );
        Widget itemBuilder(BuildContext context, int index) {
          if (index >= _images.length - _loadMoreThreshold) _requestMore();
          final item = _images[index];
          return ClipRRect(
            key: ValueKey(item.entryId),
            borderRadius: BorderRadius.circular(10),
            child: SquareImage(
              pinId: item.pinId,
              imageBlurhash: item.imageBlurhash,
              photoUrl: item.photoUrl,
              photoThumbnailUrl: item.photoThumbnailUrl,
              photoId: item.photoId,
              index: index,
              groupId: item.groupId,
              onTap: (index) {
                context.pushNamed(
                  'viewImage',
                  pathParameters: {'id': item.pinId},
                  queryParameters: item.photoId == null
                      ? {}
                      : {'photo': item.photoId},
                );
              },
            ),
          );
        }

        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          primary: true,
          // Keep nearby rows mounted; each tile loads and fades in its image as
          // it approaches the view. RemoteImage shares downloads and cache.
          scrollCacheExtent: ScrollCacheExtent.pixels(tileWidth * 2),
          slivers: [
            if (widget.header != null) SliverToBoxAdapter(child: widget.header),
            SliverPadding(
              padding: gridPadding,
              sliver: SliverGrid(
                gridDelegate: delegate,
                delegate: SliverChildBuilderDelegate(
                  itemBuilder,
                  childCount: _images.length,
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<String>) return null;
                    return _indexByEntryId[key.value];
                  },
                ),
              ),
            ),
            if (_hasMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        );
      },
    );
    // A failed refresh keeps the last-good grid; it retries in the background.
    return onRefresh == null
        ? grid
        : RefreshIndicator(onRefresh: onRefresh, child: grid);
  }
}
