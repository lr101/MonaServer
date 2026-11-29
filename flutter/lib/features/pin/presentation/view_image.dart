import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/map_home/presentation/selected_pin_card.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/pin/platform/pin_photo_saver.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_history.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_card_image.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_description.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_map.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/like_buttons.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/pop_up_menu_feed.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';

class ViewImage extends ConsumerStatefulWidget {
  const ViewImage({super.key, required this.pinId, this.initialPhotoId});

  final String pinId;
  final String? initialPhotoId;

  @override
  ConsumerState<ViewImage> createState() => _ViewImageState();
}

class _ViewImageState extends ConsumerState<ViewImage> {
  bool _isDownloadingPhoto = false;
  String? _selectedPhotoId;
  String? _placePinKey;
  Future<String?>? _placeFuture;

  @override
  void initState() {
    super.initState();
    _selectedPhotoId = widget.initialPhotoId;
  }

  @override
  void didUpdateWidget(covariant ViewImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pinId != widget.pinId ||
        oldWidget.initialPhotoId != widget.initialPhotoId) {
      _selectedPhotoId = widget.initialPhotoId;
      _placePinKey = null;
      _placeFuture = null;
    }
  }

  void _ensurePlaceLookup(PinEntity pin) {
    if (kIsWeb) return;
    final key = '${pin.pinId}:${pin.latitude}:${pin.longitude}';
    if (_placePinKey == key) return;
    _placePinKey = key;
    _placeFuture = Future<List<Placemark>>.sync(
      () => Geocoding().placemarkFromCoordinates(pin.latitude, pin.longitude),
    ).then((placemarks) {
      if (placemarks.isEmpty) return null;
      return _formatPlacemark(placemarks.first);
    }).catchError((_) => null);
  }

  void _openOnMap(PinEntity pin) {
    ref.read(mapFocusPinProvider.notifier).focus(pin);
    ref.read(navigationStateProvider.notifier).setIndex(2);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _copyCoordinates(PinEntity pin) {
    final raw =
        '${pin.latitude.toStringAsFixed(5)}, ${pin.longitude.toStringAsFixed(5)}';
    Clipboard.setData(ClipboardData(text: raw));
    _showMessage('Coordinates copied.');
  }

  @override
  Widget build(BuildContext context) {
    final pin = ref.watch(pinByIdProvider(widget.pinId));
    final toolbarPin = pin.whenOrNull(data: (value) => value);
    final currentUserId = ref.watch(userIdProvider);
    final photoHistoryState = toolbarPin == null
        ? null
        : ref.watch(pinPhotoHistoryProvider(toolbarPin.pinId));
    final photos = photoHistoryState?.value ?? const <PinPhotoDto>[];
    final originalPhoto = photos.where((photo) => photo.isOriginal).firstOrNull;
    final selectedPhoto = _selectedPhotoId == null
        ? originalPhoto
        : photos.where((photo) => photo.id == _selectedPhotoId).firstOrNull;
    final isOriginalSelected =
        _selectedPhotoId == null || selectedPhoto?.isOriginal == true;
    final originalContributorId = selectedPhoto?.contributorId;
    final selectedPhotoContributor = isOriginalSelected
        ? originalContributorId == null || originalContributorId.isEmpty
              ? toolbarPin?.creator
              : originalContributorId
        : selectedPhoto?.contributorId;
    final hasSelectedPhotoBytes = isOriginalSelected
        ? toolbarPin != null
        : selectedPhoto?.image?.isNotEmpty == true;
    final canDownloadSelectedPhoto =
        supportsPinPhotoDownload &&
        currentUserId.isNotEmpty &&
        currentUserId == selectedPhotoContributor &&
        hasSelectedPhotoBytes;
    final theme = Theme.of(context);
    final viewport = MediaQuery.sizeOf(context);

    final isLight = theme.brightness == Brightness.light;
    final isWide = viewport.width >= 840;

    final optionsAction = toolbarPin == null
        ? null
        : PopUpMenuFeed(
            pinDto: toolbarPin,
            onDownloadPhoto: canDownloadSelectedPhoto
                ? () => _downloadPhoto(
                    pinId: toolbarPin.pinId,
                    pinCreatorId: toolbarPin.creator,
                    photo: selectedPhoto,
                    isOriginal: isOriginalSelected,
                  )
                : null,
            onCopyCoordinates: () => _copyCoordinates(toolbarPin),
            isDownloadingPhoto: _isDownloadingPhoto,
            tooltip: 'Pin options',
          );

    return Scaffold(
      appBar: isWide
          ? PreferredSize(
              preferredSize: const Size.fromHeight(kToolbarHeight),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1000),
                      child: SizedBox(
                        height: kToolbarHeight,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (Navigator.of(context).canPop())
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () => Navigator.of(context).maybePop(),
                                  style: TextButton.styleFrom(
                                    foregroundColor: theme.colorScheme.onSurface,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    minimumSize: const Size(0, 40),
                                    shape: const StadiumBorder(),
                                  ),
                                  icon: const Icon(
                                    Icons.arrow_back_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Back'),
                                ),
                              ),
                            Text(
                              'Pin details',
                              textAlign: TextAlign.center,
                              style: theme.appBarTheme.titleTextStyle ??
                                  theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            if (optionsAction != null)
                              Align(
                                alignment: Alignment.centerRight,
                                child: optionsAction,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : AppBar(
              leadingWidth: Navigator.of(context).canPop() ? 64 : null,
              leading: Navigator.of(context).canPop()
                  ? Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Center(
                        child: IconButton.filledTonal(
                          tooltip: 'Back',
                          style: IconButton.styleFrom(
                            backgroundColor: isLight
                                ? theme.colorScheme.surfaceContainerHigh
                                : theme.colorScheme.surfaceContainerHighest,
                            foregroundColor: theme.colorScheme.onSurface,
                            side: isLight
                                ? null
                                : BorderSide(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.75),
                                  ),
                          ),
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    )
                  : null,
              title: const Text('Pin details'),
              actions: [
                if (optionsAction != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: optionsAction,
                  ),
              ],
            ),
      bottomNavigationBar: !isWide && toolbarPin != null
          ? SafeArea(
              top: false,
              child: Container(
                decoration: BoxDecoration(
                  color: isLight
                      ? theme.colorScheme.surfaceContainerLowest
                      : theme.colorScheme.surfaceContainer,
                  border: Border(
                    top: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.55,
                      ),
                    ),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: FilledButton.icon(
                      onPressed: () => _openOnMap(toolbarPin),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text(
                        'Open on map',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : null,
      body: pin.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text('Could not load this pin.')),
        data: (currentPin) {
          if (currentPin == null) {
            return const Center(child: Text('This pin is unavailable.'));
          }
          _ensurePlaceLookup(currentPin);
          final groupName = ref
              .watch(groupMetadataProvider(currentPin.groupId))
              .value
              ?.name;
          final photoCount = photos.isEmpty ? 1 : photos.length;
          final observedAt = isOriginalSelected
              ? currentPin.creationDate
              : selectedPhoto?.observedAt ?? currentPin.creationDate;
          final recordedSummary = photoCount > 1
              ? '${_formatRelativeAge(observedAt)} · $photoCount photos'
              : _formatRelativeAge(observedAt);

          final activePin =
              selectedPhoto != null && !selectedPhoto.isOriginal
              ? currentPin.withPhotoUpdate(selectedPhoto)
              : currentPin;

          final photoCard = Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final defaultHeight = width * 4 / 3;
                final maxHeight = isWide
                    ? defaultHeight.clamp(320.0, viewport.height * 0.72)
                    : viewport.width >= 600
                    ? defaultHeight.clamp(280.0, viewport.height * 0.54)
                    : (viewport.height * 0.42).clamp(240.0, width * 0.94);
                return FeedCardImage(
                  key: ValueKey(currentPin.pinId),
                  item: currentPin,
                  maxWidth: width,
                  maxHeight: maxHeight,
                  initialPhotoId: widget.initialPhotoId,
                  isDetail: true,
                  flushTop: true,
                  showFooter: !isWide,
                  showMiniMap: false,
                  detailMeta: recordedSummary,
                  onPhotoChanged: (photo) {
                    if (_selectedPhotoId != photo.photoId) {
                      setState(() => _selectedPhotoId = photo.photoId);
                    }
                  },
                );
              },
            ),
          );

          final metadataCard = FutureBuilder<String?>(
            future: _placeFuture,
            builder: (context, placeSnapshot) {
              final placeLabel = placeSnapshot.data;
              final rows = <Widget>[
                if (groupName != null && groupName.isNotEmpty)
                  _DetailRow(
                    leading: SmallProfilePicture.group(
                      groupId: currentPin.groupId,
                      radius: 15,
                    ),
                    label: 'Group',
                    value: groupName,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    onTap: () => context.pushNamed(
                      'groupOverview',
                      pathParameters: {'id': currentPin.groupId},
                    ),
                  ),
                if (placeLabel != null && placeLabel.isNotEmpty)
                  _DetailRow(
                    icon: Icons.place_outlined,
                    label: 'Place',
                    value: placeLabel,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    onTap: () => _openOnMap(currentPin),
                  ),
                if (currentPin.isGone)
                  _DetailRow(
                    icon: Icons.info_outline_rounded,
                    label: 'Status',
                    value: 'Marked as gone',
                  ),
              ];
              if (rows.isEmpty) return const SizedBox.shrink();
              return Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 62,
                          endIndent: 16,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      rows[i],
                    ],
                  ],
                ),
              );
            },
          );

          final locationMapCard = FutureBuilder<String?>(
            future: _placeFuture,
            builder: (context, placeSnapshot) {
              final resolvedPlace = placeSnapshot.data?.trim();
              final caption =
                  (resolvedPlace != null && resolvedPlace.isNotEmpty)
                  ? resolvedPlace
                  : 'Pinned location';
              final mapPreview = SizedBox(
                height: isWide ? 248 : 138,
                child: ref.watch(pinDetailMapPreviewBuilderProvider)(
                  currentPin,
                ),
              );
              final captionRow = Row(
                children: [
                  Icon(
                    Icons.place_outlined,
                    size: isWide ? 18 : 16,
                    color: isLight
                        ? const Color(0xFF9A5B00)
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: isWide ? 14 : null,
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              );
              if (isWide) {
                return Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      mapPreview,
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        decoration: BoxDecoration(
                          color: isLight
                              ? theme.colorScheme.surfaceContainerLowest
                              : theme.colorScheme.surfaceContainer,
                          border: Border(
                            top: BorderSide(
                              color: theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            captionRow,
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () => _openOnMap(currentPin),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(double.infinity, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                shape: const StadiumBorder(),
                              ),
                              icon: const Icon(Icons.map_outlined, size: 18),
                              label: const Text(
                                'Open on map',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _openOnMap(currentPin),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      mapPreview,
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: isLight
                              ? theme.colorScheme.surfaceContainerLowest
                              : theme.colorScheme.surfaceContainer,
                          border: Border(
                            top: BorderSide(
                              color: theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        child: captionRow,
                      ),
                    ],
                  ),
                ),
              );
            },
          );

          if (isWide) {
            final hasTitle = activePin.title?.trim().isNotEmpty ?? false;
            final hasDescription =
                activePin.description?.trim().isNotEmpty ?? false;
            final wideSummaryCard = Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasTitle)
                      Text(
                        activePin.title!.trim(),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                    if (hasDescription) ...[
                      if (hasTitle) const SizedBox(height: 6),
                      DefaultTextStyle.merge(
                        style: hasTitle
                            ? theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.4,
                              )
                            : theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                                color: theme.colorScheme.onSurface,
                              ),
                        child: FeedDescriptionExpandable(pin: activePin),
                      ),
                    ],
                    if (hasTitle || hasDescription) const SizedBox(height: 8),
                    FeedCardSubtitle(
                      pin: activePin,
                      showDescription: false,
                      showContext: false,
                      animateLikeChanges: false,
                      trailingMeta: recordedSummary,
                    ),
                  ],
                ),
              ),
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1008),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: photoCard),
                      const SizedBox(width: 24),
                      Expanded(
                        flex: 4,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            wideSummaryCard,
                            const SizedBox(height: 12),
                            metadataCard,
                            const SizedBox(height: 12),
                            locationMapCard,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      photoCard,
                      const SizedBox(height: 10),
                      metadataCard,
                      const SizedBox(height: 10),
                      locationMapCard,
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String? _formatPlacemark(Placemark placemark) {
    final parts = [
      placemark.locality,
      placemark.administrativeArea,
      placemark.country,
    ].map((part) => part?.trim()).whereType<String>().where((p) => p.isNotEmpty);
    final uniqueParts = <String>[];
    for (final part in parts) {
      if (!uniqueParts.any(
        (existing) => existing.toLowerCase() == part.toLowerCase(),
      )) {
        uniqueParts.add(part);
      }
    }
    return uniqueParts.isEmpty ? null : uniqueParts.join(', ');
  }

  String _formatRelativeAge(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inDays >= 365) {
      final years = (diff.inDays / 365).floor();
      return years == 1 ? '1 year ago' : '$years years ago';
    }
    if (diff.inDays >= 30) {
      final months = (diff.inDays / 30).floor();
      return months == 1 ? '1 month ago' : '$months months ago';
    }
    if (diff.inDays > 0) {
      return diff.inDays == 1 ? '1 day ago' : '${diff.inDays} days ago';
    }
    if (diff.inHours > 0) {
      return diff.inHours == 1 ? '1 hour ago' : '${diff.inHours} hours ago';
    }
    if (diff.inMinutes > 0) {
      return diff.inMinutes == 1
          ? '1 minute ago'
          : '${diff.inMinutes} minutes ago';
    }
    return 'Just now';
  }

  Future<void> _downloadPhoto({
    required String pinId,
    required String pinCreatorId,
    required PinPhotoDto? photo,
    required bool isOriginal,
  }) async {
    if (_isDownloadingPhoto) return;
    setState(() => _isDownloadingPhoto = true);
    _showMessage('Downloading photo…', duration: const Duration(seconds: 25));
    try {
      final bytes = await _loadPhotoBytes(
        photo: photo,
        pinId: pinId,
        pinCreatorId: pinCreatorId,
        isOriginal: isOriginal,
      );
      final name = _photoFileName(pinId, photo?.id ?? 'original');
      await savePinPhoto(bytes, name: name);
      if (mounted) _showMessage('Photo saved to your device.');
    } on _PinPhotoDownloadException {
      if (mounted) {
        _showMessage('Could not download this photo. Check your connection.');
      }
    } catch (_) {
      if (mounted) {
        _showMessage(
          'Could not save this photo. Check photo access and device storage.',
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloadingPhoto = false);
    }
  }

  Future<Uint8List> _loadPhotoBytes({
    required String pinId,
    required String pinCreatorId,
    required PinPhotoDto? photo,
    required bool isOriginal,
  }) async {
    var photoToDownload = photo;
    if (photo != null) {
      try {
        final photos = await ref
            .read(photoLibraryProvider)
            .refreshHistory(pinId)
            .timeout(const Duration(seconds: 20));
        photoToDownload = photos
            .where(
              (candidate) =>
                  candidate.id == photo.id &&
                  candidate.pinId == pinId &&
                  candidate.isOriginal == isOriginal,
            )
            .firstOrNull;
        if (photoToDownload == null) {
          throw const _PinPhotoDownloadException();
        }

        final contributorId = photoToDownload.contributorId;
        final ownerId =
            isOriginal && (contributorId == null || contributorId.isEmpty)
            ? pinCreatorId
            : contributorId;
        final currentUserId = ref.read(userIdProvider);
        if (currentUserId.isEmpty || currentUserId != ownerId) {
          throw const _PinPhotoDownloadException();
        }
      } on _PinPhotoDownloadException {
        rethrow;
      } catch (_) {
        throw const _PinPhotoDownloadException();
      }
    }

    final imageUrl =
        photoToDownload?.image ??
        (isOriginal
            ? (await ref
                      .read(remoteImageSourcesProvider)
                      .resolve(
                        RemoteImageReference(
                          kind: RemoteImageKind.pin,
                          id: pinId,
                        ),
                        attempt: 3,
                      ))
                  ?.url
            : null);
    if (imageUrl == null || imageUrl.isEmpty) {
      throw const _PinPhotoDownloadException();
    }

    final uri = Uri.tryParse(imageUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const _PinPhotoDownloadException();
    }
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          response.bodyBytes.isEmpty) {
        throw const _PinPhotoDownloadException();
      }
      return response.bodyBytes;
    } on _PinPhotoDownloadException {
      rethrow;
    } catch (_) {
      throw const _PinPhotoDownloadException();
    }
  }

  String _photoFileName(String pinId, String photoId) {
    final safePinId = pinId.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    final safePhotoId = photoId.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    return 'stick-it-$safePinId-$safePhotoId';
  }

  void _showMessage(
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: duration));
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    this.icon,
    this.leading,
    required this.label,
    required this.value,
    this.trailing,
    this.onTap,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String label;
  final String value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final leadingWidget = SizedBox(
      width: 34,
      height: 34,
      child: Center(
        child:
            leading ??
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      ),
    );
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            leadingWidget,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: MediaQuery.sizeOf(context).width >= 840
                          ? 13.5
                          : null,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: MediaQuery.sizeOf(context).width >= 840
                          ? 16
                          : null,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

class _PinPhotoDownloadException implements Exception {
  const _PinPhotoDownloadException();
}
