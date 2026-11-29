import 'dart:async';

import 'package:buff_lisa/data/repository/geo_json_repository.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/view_service.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/navigation/presentation/floating_navigation_dock.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/tiles/presentation/group_ranking_tile.dart';
import 'package:buff_lisa/widgets/tiles/presentation/user_ranking_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

/// Reserve enough room for the sleek single-row header at the active text scale.
double rankingHeaderHeight(BuildContext context, {double minimum = 42}) {
  final theme = Theme.of(context);
  final painter = TextPainter(
    text: TextSpan(text: 'Rankings', style: theme.textTheme.titleSmall),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final lineHeight = painter.height;
  painter.dispose();

  final required = 18 + lineHeight;
  return required > minimum ? required : minimum;
}

class RankingSlidingPanel extends ConsumerStatefulWidget {
  const RankingSlidingPanel({
    super.key,
    required this.headerPixelHeight,
    this.navigationClearance = 0,
    this.onRefreshRegion,
  });

  final double headerPixelHeight;

  /// Space occupied by navigation overlaid on this tray.
  final double navigationClearance;
  final FutureOr<void> Function()? onRefreshRegion;

  @override
  ConsumerState<RankingSlidingPanel> createState() =>
      _RankingSlidingPanelState();
}

class _RankingSlidingPanelState extends ConsumerState<RankingSlidingPanel> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  bool _expanded = false;
  bool _refreshingRegion = false;

  Future<void> _handleRefreshRegion() async {
    final callback = widget.onRefreshRegion;
    if (_refreshingRegion || callback == null) return;
    setState(() => _refreshingRegion = true);
    try {
      await callback();
    } finally {
      if (mounted) {
        setState(() => _refreshingRegion = false);
      }
    }
  }

  @override
  void dispose() {
    _sheetController.dispose();
    super.dispose();
  }

  void _settle(double size) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheetController.jumpTo(size);
    } else {
      unawaited(
        _sheetController.animateTo(
          size,
          duration: navigationTransitionDuration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gid = ref.watch(zoomGidProvider);
    final currentGid = gid.$1;
    final regionName = gid.$2 ?? 'Local leaderboard';

    final view = ref.watch(viewServiceProvider);
    AsyncValue<List<dynamic>?> asyncRankings;

    if (currentGid == null) {
      asyncRankings = const AsyncValue.data([]);
    } else if (view == ViewState.group) {
      asyncRankings = ref.watch(groupRankingProvider(currentGid));
    } else {
      asyncRankings = ref.watch(userRankingProvider(currentGid));
    }

    final hasRankings = asyncRankings.value?.isNotEmpty == true;

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final isWideCard =
            widget.navigationClearance == 0 && constraints.maxWidth >= 600;
        final headerHeight = rankingHeaderHeight(
          context,
          minimum: widget.headerPixelHeight,
        );
        final bottomMargin = isWideCard ? 16.0 : 0.0;
        final clearance = widget.navigationClearance.clamp(
          0.0,
          (height - headerHeight).clamp(0.0, double.infinity),
        );
        final minSize = height <= 0
            ? 0.01
            : ((headerHeight + clearance + bottomMargin) / height).clamp(
                0.01,
                1.0,
              );
        final compactEmptyTarget = height <= 0
            ? 1.0
            : ((headerHeight +
                          clearance +
                          bottomMargin +
                          (currentGid == null ? 152 : 148)) /
                      height)
                  .clamp(minSize, 1.0);
        final fullTarget = height <= 0
            ? 1.0
            : ((headerHeight + clearance + bottomMargin + 48) / height).clamp(
                0.60,
                1.0,
              );
        final maxSize = hasRankings
            ? fullTarget.clamp(minSize, 1.0)
            : compactEmptyTarget;
        final snapSizes = <double>[minSize, if (minSize < maxSize) maxSize];
        return NotificationListener<DraggableScrollableNotification>(
          onNotification: (notification) {
            final expanded = notification.extent > (minSize + maxSize) / 2;
            if (expanded != _expanded) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && expanded != _expanded) {
                  setState(() => _expanded = expanded);
                }
              });
            }
            return false;
          },
          child: DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: minSize,
            minChildSize: minSize,
            maxChildSize: maxSize,
            snap: true,
            snapSizes: snapSizes,
            builder: (context, scrollController) {
              final double screenHeight = constraints.maxHeight;
              final isLight = theme.brightness == Brightness.light;
              final traySurface = isLight
                  ? (widget.navigationClearance > 0
                        ? theme.colorScheme.surfaceContainerLow
                        : theme.colorScheme.surfaceContainerLowest)
                  : theme.colorScheme.surfaceContainerLow;
              final trayRadius = isWideCard
                  ? BorderRadius.circular(24)
                  : widget.navigationClearance > 0
                  ? BorderRadius.circular(32)
                  : const BorderRadius.vertical(top: Radius.circular(28));
              return Align(
                alignment: isWideCard
                    ? Alignment.bottomLeft
                    : Alignment.bottomCenter,
                child: Padding(
                  padding: isWideCard
                      ? const EdgeInsets.fromLTRB(16, 0, 16, 16)
                      : EdgeInsets.zero,
                  child: SizedBox(
                    width: isWideCard
                        ? 360
                        : widget.navigationClearance > 0
                        ? navigationDockWidth(constraints.maxWidth)
                        : constraints.maxWidth,
                    child: Container(
                      key: const ValueKey('ranking-tray'),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: traySurface,
                        borderRadius: trayRadius,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isLight ? 0.08 : 0.34,
                            ),
                            blurRadius: 16,
                            offset: const Offset(0, -3),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isLight ? 0.04 : 0.18,
                            ),
                            blurRadius: 4,
                            offset: const Offset(0, -1),
                          ),
                        ],
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: trayRadius,
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: isLight ? 0.65 : 0.60,
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          Semantics(
                            button: true,
                            label: _expanded
                                ? 'Collapse rankings'
                                : 'Expand rankings',
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () =>
                                    _settle(_expanded ? minSize : maxSize),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onVerticalDragUpdate: (details) {
                                    // Convert pixel drag to percentage change
                                    final double delta =
                                        details.primaryDelta! / screenHeight;
                                    final double newSize =
                                        (_sheetController.size - delta).clamp(
                                          minSize,
                                          maxSize,
                                        );
                                    _sheetController.jumpTo(newSize);
                                  },
                                  onVerticalDragEnd: (details) {
                                    // Simple snap logic on release
                                    final double currentSize =
                                        _sheetController.size;
                                    final double velocity =
                                        details.velocity.pixelsPerSecond.dy;

                                    double target = minSize;
                                    if (velocity < -500) {
                                      target = maxSize; // Fast flick up
                                    } else if (velocity > 500) {
                                      target = minSize; // Fast flick down
                                    } else {
                                      // Closest snap point
                                      target =
                                          (currentSize - minSize).abs() <
                                              (currentSize - maxSize).abs()
                                          ? minSize
                                          : maxSize;
                                    }

                                    _settle(target);
                                  },
                                  child: _buildHeaderContent(
                                    context,
                                    theme,
                                    regionName,
                                    asyncRankings,
                                    view,
                                    traySurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: ClipRect(
                              child: CustomScrollView(
                                controller:
                                    scrollController, // Linked to sheet logic
                                physics: const AlwaysScrollableScrollPhysics(),
                                slivers: [
                                  const SliverToBoxAdapter(
                                    child: SizedBox(height: 6),
                                  ),
                                  _buildRankingList(
                                    context,
                                    theme,
                                    asyncRankings,
                                    view,
                                    currentGid: currentGid,
                                    regionName: regionName,
                                  ),
                                  const SliverPadding(
                                    padding: EdgeInsets.only(bottom: 16),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: clearance),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  dynamic _getMyRanking(List<dynamic>? rankings, ViewState view) {
    if (rankings == null || rankings.isEmpty) return null;

    if (view == ViewState.group) {
      final myUserGroups = ref.read(userGroupServiceProvider).value ?? [];
      final myGroupIds = myUserGroups.map((e) => e.groupId).toSet();

      try {
        return rankings.firstWhere(
          (r) =>
              r is GroupRankingDtoInner &&
              myGroupIds.contains(r.groupInfoDto?.id),
        );
      } catch (e) {
        return null;
      }
    } else {
      // Find the user's own ranking entry
      final myUserId = ref.read(userIdProvider);
      try {
        return rankings.firstWhere(
          (r) => r is UserRankingDtoInner && r.userInfoDto?.userId == myUserId,
        );
      } catch (e) {
        return null;
      }
    }
  }

  Widget _buildHeaderContent(
    BuildContext context,
    ThemeData theme,
    String title,
    AsyncValue<List<dynamic>?> asyncRankings,
    ViewState view,
    Color headerBg,
  ) {
    // Extract the specific ranking item for "Me"
    final myRankItem = asyncRankings.value != null
        ? _getMyRanking(asyncRankings.value, view)
        : null;

    final isLight = theme.brightness == Brightness.light;
    final accentColor = isLight
        ? const Color(0xFF9A5B00)
        : theme.colorScheme.primary;

    return Container(
      width: double.infinity,
      height: rankingHeaderHeight(context, minimum: widget.headerPixelHeight),
      decoration: BoxDecoration(
        color: headerBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Subtle drag indicator
          Container(
            width: 30,
            height: 3.5,
            decoration: BoxDecoration(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.leaderboard_outlined,
                    size: 18,
                    color: accentColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Rankings',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: MediaQuery.sizeOf(context).width >= 820
                                ? 15.5
                                : null,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          '·',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: MediaQuery.sizeOf(context).width >= 820
                                ? 14
                                : null,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.72),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Flexible(
                        flex: 2,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: MediaQuery.sizeOf(context).width >= 820
                                ? 13.5
                                : null,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (myRankItem != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 0,
                    child: _buildMyRankBadge(
                      context,
                      theme,
                      myRankItem,
                      view,
                      asyncRankings.value?.length,
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                Icon(
                  _expanded ? Icons.expand_more : Icons.expand_less,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                  semanticLabel: '',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMyRankBadge(
    BuildContext context,
    ThemeData theme,
    dynamic item,
    ViewState view,
    int? length,
  ) {
    int? rank;
    int? points;
    String? id;

    if (item is GroupRankingDtoInner) {
      rank = item.rankNr;
      points = item.points;
      id = item.groupInfoDto?.id;
    } else if (item is UserRankingDtoInner) {
      rank = item.rankNr;
      points = item.points;
      id = item.userInfoDto?.userId;
    }
    if (rank == null || points == null || id == null) return const SizedBox();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item is GroupRankingDtoInner)
            SmallProfilePicture.group(groupId: id, radius: 9)
          else
            SmallProfilePicture.user(userId: id, radius: 9),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              "#$rank of ${length ?? 0}",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRankingList(
    BuildContext context,
    ThemeData theme,
    AsyncValue<List<dynamic>?> asyncRankings,
    ViewState view, {
    required String? currentGid,
    required String regionName,
  }) {
    return asyncRankings.when(
      data: (rankings) {
        if (rankings == null || rankings.isEmpty) {
          final isUnresolvedRegion = currentGid == null;
          final title = isUnresolvedRegion
              ? 'Region not detected here'
              : view == ViewState.group
              ? 'No ranked groups in $regionName'
              : 'No ranked hunters in $regionName';
          final subtitle = isUnresolvedRegion
              ? 'Couldn’t identify a region for this map area. Move the map or try again.'
              : 'Pins posted to public groups count toward regional rankings.';
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.32,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (!isUnresolvedRegion)
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => ref
                                .read(navigationStateProvider.notifier)
                                .setIndex(1),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(
                              Icons.add_a_photo_outlined,
                              size: 16,
                            ),
                            label: const Text('Add sticker'),
                          ),
                        ),
                      if (!isUnresolvedRegion && widget.onRefreshRegion != null)
                        const SizedBox(width: 8),
                      if (widget.onRefreshRegion != null)
                        OutlinedButton.icon(
                          onPressed: _refreshingRegion
                              ? null
                              : _handleRefreshRegion,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurface,
                            minimumSize: const Size(0, 38),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: const StadiumBorder(),
                          ),
                          icon: _refreshingRegion
                              ? SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(
                            _refreshingRegion
                                ? 'Checking…'
                                : isUnresolvedRegion
                                ? 'Check this map area'
                                : 'Refresh',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }
        return SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            if (view == ViewState.group) {
              return listBuilderGroup(
                context,
                rankings[index] as GroupRankingDtoInner,
                index,
              );
            } else {
              return listBuilderUser(
                context,
                rankings[index] as UserRankingDtoInner,
                index,
              );
            }
          }, childCount: rankings.length),
        );
      },
      loading: () => const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (err, stack) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Currently unavailable',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.onRefreshRegion != null) ...[
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: _refreshingRegion ? null : _handleRefreshRegion,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: _refreshingRegion
                      ? SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(_refreshingRegion ? 'Checking…' : 'Try again'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget listBuilderGroup(
    BuildContext context,
    GroupRankingDtoInner item,
    int index,
  ) {
    return GroupRankingTile(groupDto: item, height: 40);
  }

  Widget listBuilderUser(
    BuildContext context,
    UserRankingDtoInner item,
    int index,
  ) {
    return UserRankingTile(user: item, height: 40);
  }
}
