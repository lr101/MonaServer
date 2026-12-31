import 'dart:async';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/camera/presentation/camera.dart';
import 'package:buff_lisa/features/feed/presentation/active_group_feed.dart';
import 'package:buff_lisa/features/group_user_list/presentation/user_groups.dart';
import 'package:buff_lisa/features/map_home/presentation/map_home.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/navigation/presentation/adaptive_navigation.dart';
import 'package:buff_lisa/features/navigation/presentation/navigation_pages.dart';
import 'package:buff_lisa/features/profile/presentation/user_profile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class Navigation extends ConsumerStatefulWidget {
  const Navigation({super.key});

  @override
  ConsumerState<Navigation> createState() => _NavigationState();
}

class _NavigationState extends ConsumerState<Navigation> {
  static const int _warmFeedImageCount = 4;
  Timer? _feedWarmTimer;
  bool _warmedFeedImages = false;

  @override
  void initState() {
    super.initState();
    _feedWarmTimer = Timer(
      const Duration(milliseconds: 450),
      _warmCachedFeedImages,
    );
  }

  @override
  void dispose() {
    _feedWarmTimer?.cancel();
    super.dispose();
  }

  void _warmCachedFeedImages() {
    if (!mounted || _warmedFeedImages) return;
    if (!ref.read(accountSessionProvider).isActive) return;
    final pins = ref.read(sortedActivatedPinsProvider).value;
    if (pins == null || pins.isEmpty) return;
    _warmedFeedImages = true;
    final media = MediaQuery.maybeOf(context);
    final screenWidth = media?.size.width ?? 400.0;
    final dpr = media?.devicePixelRatio ?? 2.0;
    final isTwoColumns = screenWidth >= 900;
    final logicalWidth = isTwoColumns
        ? ((screenWidth -
                  (((screenWidth - 1008.0) / 2).clamp(16.0, double.infinity)) *
                      2 -
                  16.0) /
              2)
        : (screenWidth - 32.0).clamp(0.0, 520.0);
    final fullCacheWidth = (logicalWidth * dpr).ceil().clamp(1, 2160);
    final thumbCacheWidth = (logicalWidth * dpr).ceil().clamp(1, 720);

    RemoteImageSources sources;
    try {
      sources = ref.read(remoteImageSourcesProvider);
    } catch (error, stack) {
      reportFailure(FailureSite.feedPrefetch, error, stack);
      return;
    }

    for (final pin in pins.take(_warmFeedImageCount)) {
      final reference = RemoteImageReference(
        kind: RemoteImageKind.pin,
        id: pin.pinId,
        photoId: pin.photoId,
        thumbnailUrl: pin.photoThumbnailUrl,
        imageUrl: pin.photoUrl,
      );
      unawaited(() async {
        final full = await sources.resolveLocalOnly(reference, attempt: 1);
        if (!mounted) return;
        if (full != null) {
          await precacheImage(
            remoteImageProvider(full, cacheWidth: fullCacheWidth),
            context,
            onError: (Object error, StackTrace? stack) {
              reportFailure(
                FailureSite.feedPrefetch,
                error,
                stack ?? StackTrace.current,
              );
            },
          );
          return;
        }
        final thumb = await sources.resolveLocalOnly(reference, attempt: 0);
        if (!mounted || thumb == null) return;
        await precacheImage(
          remoteImageProvider(thumb, cacheWidth: thumbCacheWidth),
          context,
          onError: (Object error, StackTrace? stack) {
            reportFailure(
              FailureSite.feedPrefetch,
              error,
              stack ?? StackTrace.current,
            );
          },
        );
      }());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(navigationStateProvider);

    return AdaptiveNavigation(
      selectedIndex: state,
      onDestinationSelected: onItemTapped,
      child: NavigationPages(
        selectedIndex: state,
        children: [
          const UserGroups(),
          Camera(isActive: state == 1),
          const MapHome(),
          const ActiveGroupFeed(),
          const UserProfile(),
        ],
      ),
    );
  }

  void onItemTapped(int index) {
    ref.read(navigationStateProvider.notifier).setIndex(index);
  }
}
