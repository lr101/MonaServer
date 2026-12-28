import 'dart:collection';

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/clickable_names/presentation/clickable_group.dart';
import 'package:buff_lisa/widgets/clickable_names/presentation/clickable_user.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/pop_up_menu_feed.dart';
import 'package:buff_lisa/widgets/tiles/presentation/batch.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:material_ui/material_ui.dart';

class FeedCardImageHeader extends ConsumerStatefulWidget {
  const FeedCardImageHeader({
    super.key,
    required this.pin,
    this.distance,
    this.showOptions = true,
    this.showLocation = true,
  });

  final PinEntity pin;
  final double? distance;
  final bool showOptions;
  final bool showLocation;

  @override
  ConsumerState<FeedCardImageHeader> createState() =>
      _FeedCardImageHeaderState();
}

class _FeedCardImageHeaderState extends ConsumerState<FeedCardImageHeader> {
  static const int _maxCachedLocations = 200;
  static final LinkedHashMap<String, Future<List<Placemark>>> _locationCache =
      LinkedHashMap();

  Future<List<Placemark>>? _location;

  static Future<List<Placemark>> _lookupLocation(double lat, double lon) {
    final key = '${lat.toStringAsFixed(3)},${lon.toStringAsFixed(3)}';
    final existing = _locationCache.remove(key);
    if (existing != null) {
      _locationCache[key] = existing;
      return existing;
    }
    final future = Future<List<Placemark>>.sync(
      () => Geocoding().placemarkFromCoordinates(lat, lon),
    ).catchError((_) => <Placemark>[]);
    _locationCache[key] = future;
    while (_locationCache.length > _maxCachedLocations) {
      _locationCache.remove(_locationCache.keys.first);
    }
    return future;
  }

  @override
  void initState() {
    super.initState();
    _loadLocation();
  }

  @override
  void didUpdateWidget(covariant FeedCardImageHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pin.latitude != widget.pin.latitude ||
        oldWidget.pin.longitude != widget.pin.longitude ||
        oldWidget.distance != widget.distance ||
        oldWidget.showLocation != widget.showLocation) {
      _loadLocation();
    }
  }

  void _loadLocation() {
    _location = widget.showLocation && widget.distance == null && !kIsWeb
        ? _lookupLocation(widget.pin.latitude, widget.pin.longitude)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final authorId = widget.pin.creator;
    final author = authorId.isEmpty
        ? widget.pin.contributorUsername ?? 'Former user'
        : ref.watch(userByIdUsernameProvider(authorId)).value ??
              widget.pin.contributorUsername ??
              'Former user';
    final selectedBatch = authorId.isEmpty
        ? null
        : ref.watch(userByIdSelectedBatchProvider(authorId)).value;
    final selectedBatchColor = authorId.isEmpty
        ? null
        : ref.watch(
            userServiceProvider(authorId)
                .select((user) => user.value?.selectedBatchColor),
          );

    final header = Row(
      children: [
        _OverlappingProfilePictures(
          authorId: authorId,
          groupId: widget.pin.groupId,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: authorId.isEmpty
                        ? Text(
                            author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: MediaQuery.sizeOf(context).width >= 720
                                  ? 15
                                  : 14,
                              height: 1.1,
                              shadows: const [
                                Shadow(
                                  color: Color(0x73000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                          )
                        : ClickableUser(
                            userId: authorId,
                            child: Text(
                              author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize:
                                    MediaQuery.sizeOf(context).width >= 720
                                    ? 15
                                    : 14,
                                height: 1.1,
                                shadows: const [
                                  Shadow(
                                    color: Color(0x73000000),
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  if (selectedBatch != null) ...[
                    const SizedBox(width: 5),
                    Batch(
                      batchId: selectedBatch,
                      fontSize: 7,
                      colorOverride: selectedBatchColor,
                    ),
                  ],
                ],
              ),
              if (widget.showLocation) ...[
                const SizedBox(height: 1),
                _locationLabel(context),
              ],
            ],
          ),
        ),
        if (widget.showOptions) PopUpMenuFeed(pinDto: widget.pin),
      ],
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: header,
    );
  }

  Widget _locationLabel(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Colors.white.withValues(alpha: 0.86),
      fontStyle: FontStyle.normal,
      fontWeight: FontWeight.w500,
      fontSize: 12,
      height: 1.2,
      shadows: const [
        Shadow(color: Color(0x73000000), blurRadius: 4, offset: Offset(0, 1)),
      ],
    );
    if (widget.distance case final distance?) {
      final text = distance >= 1000
          ? '~ ${(distance / 1000).toStringAsFixed(1)} km near you'
          : '~ ${distance.toInt()} m near you';
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textStyle,
      );
    }
    final fallbackCoords = _coordinateFallback(
      widget.pin.latitude,
      widget.pin.longitude,
    );
    if (kIsWeb || _location == null) {
      if (fallbackCoords == null) return const SizedBox.shrink();
      return Text(
        fallbackCoords,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textStyle,
      );
    }

    return FutureBuilder<List<Placemark>>(
      future: _location,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          if (fallbackCoords == null) return const SizedBox.shrink();
          return Text(
            fallbackCoords,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle,
          );
        }
        final placemarks = snapshot.data;
        final label = placemarks == null || placemarks.isEmpty
            ? null
            : _placemarkLabel(placemarks.first);
        final resolved = (label != null && label.isNotEmpty)
            ? label
            : fallbackCoords;
        if (resolved == null || resolved.isEmpty) {
          return const SizedBox.shrink();
        }
        return Text(
          resolved,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textStyle,
        );
      },
    );
  }

  String? _coordinateFallback(double latitude, double longitude) {
    if (latitude == 0 && longitude == 0) return null;
    final latDir = latitude >= 0 ? 'N' : 'S';
    final lonDir = longitude >= 0 ? 'E' : 'W';
    return '${latitude.abs().toStringAsFixed(2)}° $latDir, '
        '${longitude.abs().toStringAsFixed(2)}° $lonDir';
  }

  String? _placemarkLabel(Placemark placemark) {
    final parts =
        [placemark.locality, placemark.administrativeArea, placemark.country]
            .map((part) => part?.trim())
            .whereType<String>()
            .where((part) => part.isNotEmpty);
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
}

class _OverlappingProfilePictures extends StatelessWidget {
  const _OverlappingProfilePictures({
    required this.authorId,
    required this.groupId,
  });

  final String authorId;
  final String groupId;

  @override
  Widget build(BuildContext context) {
    final userAvatar = authorId.isEmpty
        ? const CircleAvatar(
            radius: 12,
            child: Icon(Icons.person_outline, size: 18),
          )
        : ClickableUser(
            userId: authorId,
            child: SmallProfilePicture.user(userId: authorId, radius: 9),
          );

    return SizedBox(
      width: 40,
      height: 24,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(left: 0, top: 0, child: _avatarOutline(userAvatar)),
          Positioned(
            left: 15,
            top: 0,
            child: _avatarOutline(
              ClickableGroup(
                groupId: groupId,
                child: SmallProfilePicture.group(groupId: groupId, radius: 9),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarOutline(Widget child) => Container(
    foregroundDecoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white),
    ),
    child: child,
  );
}
