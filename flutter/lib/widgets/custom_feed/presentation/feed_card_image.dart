import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_carousel.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_history.dart';
import 'package:buff_lisa/widgets/custom_feed/data/feed_map_state.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_card_image_header.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_description.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_map.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/like_buttons.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/remote_pin_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

class FeedCardImage extends ConsumerStatefulWidget {
  const FeedCardImage({
    super.key,
    required this.item,
    required this.maxHeight,
    required this.maxWidth,
    this.distance,
    this.rotateHeader = false,
    this.onTab,
    this.initialPhotoId,
    this.onPhotoChanged,
    this.isDetail = false,
    this.flushTop = false,
    this.showFooter = true,
    this.showMiniMap = true,
    this.detailMeta,
  });
  final PinEntity item;
  final double maxWidth;
  final double maxHeight;
  final double? distance;
  final bool rotateHeader;
  final dynamic Function(LatLng location, double zoom)? onTab;
  final String? initialPhotoId;
  final ValueChanged<PinEntity>? onPhotoChanged;
  final bool isDetail;
  final bool flushTop;
  final bool showFooter;
  final bool showMiniMap;
  final String? detailMeta;
  @override
  ConsumerState<FeedCardImage> createState() => _FeedCardImageState();
}

class _FeedCardImageState extends ConsumerState<FeedCardImage> {
  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant FeedCardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.entryId != widget.item.entryId ||
        oldWidget.initialPhotoId != widget.initialPhotoId) {
      _selectedIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final parent = widget.item.isPhotoUpdate
        ? ref.watch(pinByIdProvider(widget.item.pinId)).value ?? widget.item
        : widget.item;
    final history = ref.watch(pinPhotoHistoryProvider(parent.pinId));
    final photos = [...?history.value];
    if (widget.item.isPhotoUpdate &&
        !photos.any((p) => p.id == widget.item.photoId)) {
      photos.add(
        PinPhotoDto(
          id: widget.item.photoId!,
          pinId: parent.pinId,
          contributorId: widget.item.creator.isEmpty
              ? null
              : widget.item.creator,
          contributorUsername: widget.item.contributorUsername ?? 'Former user',
          observedAt: widget.item.creationDate,
          image: widget.item.photoUrl,
          imageThumbnail: widget.item.photoThumbnailUrl,
          imageBlurhash: widget.item.imageBlurhash,
          caption: widget.item.description,
          isOriginal: false,
        ),
      );
    }
    final originalPhoto = photos.where((photo) => photo.isOriginal).firstOrNull;
    final updates = photos.where((p) => !p.isOriginal).toList();
    final initialId = widget.initialPhotoId ?? widget.item.photoId;
    final selectedPhoto = _selectedIndex == null
        ? photos.where((p) => p.id == initialId).firstOrNull
        : _selectedIndex == 0
        ? photos.where((p) => p.isOriginal).firstOrNull
        : _selectedIndex! <= updates.length
        ? updates[_selectedIndex! - 1]
        : null;
    var selected = selectedPhoto != null && !selectedPhoto.isOriginal
        ? parent.withPhotoUpdate(selectedPhoto)
        : parent;
    if (_selectedIndex == null &&
        selectedPhoto == null &&
        widget.item.isPhotoUpdate) {
      selected = widget.item;
    }

    final showPhoto = ref.watch(feedMapStateProvider(widget.item.entryId));
    final overlayTheme = Theme.of(context).copyWith(
      colorScheme: const ColorScheme.dark(),
      textTheme: Theme.of(context).textTheme
          .apply(bodyColor: Colors.white, displayColor: Colors.white),
      iconTheme: const IconThemeData(color: Colors.white),
    );
    void openDetails() => context.pushNamed(
      'viewImage',
      pathParameters: {'id': parent.pinId},
      queryParameters: {
        if (selected.photoId != null) 'photo': selected.photoId,
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: widget.maxWidth,
          height: widget.maxHeight,
          child: ClipRRect(
            borderRadius: widget.flushTop
                ? BorderRadius.zero
                : BorderRadius.circular(14),
            child: PinPhotoCarousel(
              key: ValueKey(widget.item.entryId),
              pinId: parent.pinId,
              originalImageBlurhash:
                  parent.imageBlurhash ?? originalPhoto?.imageBlurhash,
              fit: BoxFit.cover,
              photos: photos,
              initialPhotoId: initialId,
              onPageChanged: (index) => _selectPhoto(index, parent, updates),
              onTap: widget.isDetail ? null : openDetails,
              onDoubleTap: () => _like(selected),
              overlayBuilder: (context, index, count, previous, next) => Stack(
                children: [
                  if (!showPhoto) ...[
                    Positioned.fill(
                      child: ref.watch(feedMapBuilderProvider)(widget.item),
                    ),
                  ],
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.56),
                            Colors.black.withValues(alpha: 0.24),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.64, 1.0],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 4, 14),
                        child: Theme(
                          data: overlayTheme,
                          child: FeedCardImageHeader(
                            pin: selected,
                            distance: widget.distance,
                            showOptions: !widget.isDetail,
                            showLocation: !widget.isDetail,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showPhoto && count > 1)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _photoNavigation(
                              'Previous photo',
                              Icons.chevron_left,
                              previous,
                            ),
                            _photoNavigation(
                              'Next photo',
                              Icons.chevron_right,
                              next,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (showPhoto && count > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 12,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 3,
                            ),
                            child: _PhotoProgressDots(
                              index: index,
                              count: count,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.showMiniMap) ...[
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        width: 88,
                        height: 84,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.88),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11.5),
                          child: Material(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            child: InkWell(
                              onTap: () => ref
                                  .read(
                                    feedMapStateProvider(widget.item.entryId)
                                        .notifier,
                                  )
                                  .update(),
                              child: showPhoto
                                  ? Semantics(
                                      button: true,
                                      label: 'Show map',
                                      child: ref.watch(feedMapBuilderProvider)(
                                        widget.item,
                                      ),
                                    )
                                  : Tooltip(
                                      message: 'Show photo',
                                      child: RemotePinImage(
                                        pinId: parent.pinId,
                                        photoId: selected.photoId,
                                        thumbnailUrl:
                                            selected.photoThumbnailUrl ??
                                            originalPhoto?.imageThumbnail,
                                        imageUrl:
                                            selected.photoUrl ??
                                            originalPhoto?.image,
                                        blurhash: selected.imageBlurhash,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 11.5,
                      bottom: 11.5,
                      width: 85,
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.74),
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(11),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!showPhoto) ...[
                                  const Icon(
                                    Icons.photo_outlined,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Flexible(
                                  child: Text(
                                    showPhoto
                                        ? (widget.isDetail
                                              ? 'Map preview'
                                              : 'Map')
                                        : 'Photo',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (widget.showFooter) ...[
          if (selected.title?.trim().isNotEmpty ?? false)
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.flushTop
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                    : 4,
                widget.flushTop
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 14 : 12)
                    : 10,
                widget.flushTop
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                    : 4,
                0,
              ),
              child: widget.isDetail
                  ? Text(
                      selected.title!.trim(),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: MediaQuery.sizeOf(context).width >= 720
                            ? 17.5
                            : null,
                      ),
                    )
                  : InkWell(
                      onTap: openDetails,
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              selected.title!.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize:
                                        MediaQuery.sizeOf(context).width >= 720
                                        ? 17.5
                                        : null,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: MediaQuery.sizeOf(context).width >= 720
                                ? 20
                                : 18,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
            ),
          if (selected.description?.trim().isNotEmpty ?? false)
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.flushTop
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                    : 4,
                (selected.title?.trim().isNotEmpty ?? false)
                    ? 4
                    : (widget.flushTop ? 12 : 10),
                widget.flushTop
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                    : 4,
                0,
              ),
              child: DefaultTextStyle.merge(
                style: (selected.title?.trim().isNotEmpty ?? false)
                    ? Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: MediaQuery.sizeOf(context).width >= 720
                            ? 14.5
                            : null,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.35,
                      )
                    : Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: MediaQuery.sizeOf(context).width >= 720
                            ? 16.5
                            : 15,
                        height: 1.3,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                child: FeedDescriptionExpandable(pin: selected),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              widget.flushTop
                  ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                  : 4,
              (selected.title?.trim().isNotEmpty ?? false) ||
                      (selected.description?.trim().isNotEmpty ?? false)
                  ? (MediaQuery.sizeOf(context).width >= 720 ? 4 : 2)
                  : (widget.flushTop ? 6 : 4),
              widget.flushTop
                  ? (MediaQuery.sizeOf(context).width >= 720 ? 16 : 14)
                  : 4,
              widget.flushTop
                  ? (MediaQuery.sizeOf(context).width >= 720 ? 12 : 8)
                  : 2,
            ),
            child: FeedCardSubtitle(
              pin: selected,
              showDescription: false,
              showContext: !widget.isDetail,
              animateLikeChanges: false,
              trailingMeta: widget.isDetail ? widget.detailMeta : null,
            ),
          ),
        ],
      ],
    );
  }

  Widget _photoNavigation(
    String label,
    IconData icon,
    VoidCallback? onPressed,
  ) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    style: IconButton.styleFrom(
      backgroundColor: Colors.black54,
      foregroundColor: Colors.white,
      disabledBackgroundColor: Colors.black26,
      disabledForegroundColor: Colors.white54,
    ),
    icon: Icon(icon),
  );

  void _selectPhoto(int index, PinEntity parent, List<PinPhotoDto> updates) {
    setState(() => _selectedIndex = index);
    final selectedPhoto = index == 0 || index > updates.length
        ? null
        : updates[index - 1];
    widget.onPhotoChanged?.call(
      selectedPhoto == null ? parent : parent.withPhotoUpdate(selectedPhoto),
    );
  }

  void _like(PinEntity selected) {
    final userId = ref.read(globalDataServiceProvider).userId;
    if (userId != null) {
      ref
          .read(likeServiceProvider(selected.entryId).notifier)
          .addLike(selected.creator, CreateLikeDto(userId: userId, like: true));
    }
  }
}

class _PhotoProgressDots extends StatefulWidget {
  const _PhotoProgressDots({required this.index, required this.count});

  static const _maximumVisibleDots = 10;
  static const _dotSlotWidth = 9.0;
  static const _selectedExtraWidth = 7.0;

  final int index;
  final int count;

  @override
  State<_PhotoProgressDots> createState() => _PhotoProgressDotsState();
}

class _PhotoProgressDotsState extends State<_PhotoProgressDots> {
  late int _previousFirstVisibleIndex;
  late int _previousVisibleCount;
  var _hasPreviousWindow = false;
  var _entryDirection = 1;

  @override
  void initState() {
    super.initState();
    _previousFirstVisibleIndex = _firstVisibleIndex(widget.index, widget.count);
    _previousVisibleCount = _visibleCount(widget.count);
  }

  @override
  void didUpdateWidget(covariant _PhotoProgressDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    _previousFirstVisibleIndex = _firstVisibleIndex(
      oldWidget.index,
      oldWidget.count,
    );
    _previousVisibleCount = _visibleCount(oldWidget.count);
    _hasPreviousWindow = true;

    final nextFirstVisibleIndex = _firstVisibleIndex(
      widget.index,
      widget.count,
    );
    if (nextFirstVisibleIndex > _previousFirstVisibleIndex) {
      _entryDirection = 1;
    } else if (nextFirstVisibleIndex < _previousFirstVisibleIndex) {
      _entryDirection = -1;
    } else {
      _entryDirection = widget.index >= oldWidget.index ? 1 : -1;
    }
  }

  static int _visibleCount(int count) =>
      count < _PhotoProgressDots._maximumVisibleDots
      ? count
      : _PhotoProgressDots._maximumVisibleDots;

  static int _firstVisibleIndex(int index, int count) {
    final visibleCount = _visibleCount(count);
    if (visibleCount == 0 || index < visibleCount) return 0;
    final maximumStart = count - visibleCount;
    final firstVisibleIndex = index - visibleCount + 1;
    return firstVisibleIndex > maximumStart ? maximumStart : firstVisibleIndex;
  }

  @override
  Widget build(BuildContext context) {
    final visibleCount = _visibleCount(widget.count);
    final firstVisibleIndex = _firstVisibleIndex(widget.index, widget.count);
    final lastVisibleIndex = firstVisibleIndex + visibleCount - 1;
    final farthestDistance =
        (widget.index - firstVisibleIndex) > (lastVisibleIndex - widget.index)
        ? widget.index - firstVisibleIndex
        : lastVisibleIndex - widget.index;

    return Semantics(
      label: 'Photo ${widget.index + 1} of ${widget.count}',
      child: ExcludeSemantics(
        child: SizedBox(
          width:
              visibleCount * _PhotoProgressDots._dotSlotWidth +
              (visibleCount > 0 ? _PhotoProgressDots._selectedExtraWidth : 0),
          height: 9,
          child: ClipRect(
            child: Stack(
              children: [
                for (var slot = 0; slot < visibleCount; slot++) ...[
                  _positionedDot(
                    slot: slot,
                    dotIndex: firstVisibleIndex + slot,
                    farthestDistance: farthestDistance,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _positionedDot({
    required int slot,
    required int dotIndex,
    required int farthestDistance,
  }) {
    final wasVisible =
        _hasPreviousWindow &&
        dotIndex >= _previousFirstVisibleIndex &&
        dotIndex < _previousFirstVisibleIndex + _previousVisibleCount;

    final slotWidth =
        _PhotoProgressDots._dotSlotWidth +
        (dotIndex == widget.index ? _PhotoProgressDots._selectedExtraWidth : 0);
    return AnimatedPositioned(
      key: ValueKey(dotIndex),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      // Reserve the pill's extra width before laying out its neighbors.
      left:
          slot * _PhotoProgressDots._dotSlotWidth +
          (dotIndex > widget.index
              ? _PhotoProgressDots._selectedExtraWidth
              : 0),
      top: 2,
      width: slotWidth,
      height: 5,
      child: _PhotoDotEntrance(
        animate: _hasPreviousWindow && !wasVisible,
        direction: _entryDirection,
        width: slotWidth,
        child: Align(
          alignment: Alignment.centerLeft,
          child: _dot(dotIndex, farthestDistance),
        ),
      ),
    );
  }

  Widget _dot(int dotIndex, int farthestDistance) {
    final isSelected = dotIndex == widget.index;
    final distance = (dotIndex - widget.index).abs();
    final opacity = isSelected || farthestDistance == 0
        ? 1.0
        : 1 - .2 * distance / farthestDistance;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      opacity: opacity,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        width: isSelected ? 12 : 5,
        height: 5,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 2)],
        ),
      ),
    );
  }
}

class _PhotoDotEntrance extends StatefulWidget {
  const _PhotoDotEntrance({
    required this.animate,
    required this.direction,
    required this.width,
    required this.child,
  });

  final bool animate;
  final int direction;
  final double width;
  final Widget child;

  @override
  State<_PhotoDotEntrance> createState() => _PhotoDotEntranceState();
}

class _PhotoDotEntranceState extends State<_PhotoDotEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.animate ? 0 : 1,
    );
    if (widget.animate) _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: SizedBox(width: widget.width, height: 5, child: widget.child),
    builder: (context, child) => Opacity(
      opacity: _controller.value,
      child: Transform.translate(
        offset: Offset(
          widget.direction * (1 - _controller.value) * widget.width,
          0,
        ),
        child: child,
      ),
    ),
  );
}
