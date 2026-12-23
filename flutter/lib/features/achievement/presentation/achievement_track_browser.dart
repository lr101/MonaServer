import 'package:buff_lisa/features/achievement/presentation/achievement_card.dart';
import 'package:material_ui/material_ui.dart';

class AchievementTrackData<T> {
  const AchievementTrackData({
    required this.id,
    required this.title,
    required this.tiers,
  });
  final String id;
  final String title;
  final List<T> tiers;
}

IconData achievementTrackIcon(String id) => switch (id) {
  'sticks' || 'active_pins' => Icons.add_location_alt_outlined,
  'photos' => Icons.photo_library_outlined,
  'updates' || 'photo_updates' => Icons.add_photo_alternate_outlined,
  'gone_pins' => Icons.visibility_off_outlined,
  'places' => Icons.public,
  'groups' || 'members' => Icons.groups_outlined,
  'contributors' || 'contributing_groups' => Icons.person_add_alt,
  'likes_given' => Icons.thumb_up_outlined,
  _ => Icons.favorite_outline,
};

/// Current goals first, with an explicit catalog of every tier.
class AchievementTrackBrowser<T> extends StatefulWidget {
  const AchievementTrackBrowser({
    super.key,
    required this.tracks,
    this.title = 'Achievements',
    this.showTitle = true,
    required this.tierBuilder,
    required this.isClaimed,
    required this.isReady,
    required this.progress,
    this.onCollectAll,
  });
  final List<AchievementTrackData<T>> tracks;
  final String title;
  final bool showTitle;
  final Widget Function(BuildContext context, T tier) tierBuilder;
  final bool Function(T tier) isClaimed;
  final bool Function(T tier) isReady;
  final double Function(T tier) progress;
  final Future<void> Function(List<T> readyTiers)? onCollectAll;
  @override
  State<AchievementTrackBrowser<T>> createState() =>
      _AchievementTrackBrowserState<T>();
}

class _AchievementTrackBrowserState<T>
    extends State<AchievementTrackBrowser<T>> {
  String? _trackId;
  bool _collectingAll = false;
  T _active(AchievementTrackData<T> track) =>
      track.tiers[activeAchievementTierIndex(track.tiers, widget.isClaimed)];
  int _priority(AchievementTrackData<T> track) => widget.isReady(_active(track))
      ? 0
      : track.tiers.every(widget.isClaimed)
      ? 2
      : 1;
  Widget _tier(
    AchievementTrackData<T> track,
    T tier, {
    bool hasBulkCollect = false,
  }) => AchievementTrackScope(
    icon: achievementTrackIcon(track.id),
    title: track.title,
    hasBulkCollect: hasBulkCollect,
    child: Builder(builder: (context) => widget.tierBuilder(context, tier)),
  );
  Widget _heading(BuildContext context, String text, {double topPadding = 12}) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    return Padding(
      padding: EdgeInsets.only(
        top: isWide ? topPadding + 4 : topPadding,
        bottom: isWide ? 8 : 6,
      ),
      child: Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          fontSize: isWide ? 16 : 15.5,
          color: theme.colorScheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  List<Widget> _buildCardLayout(
    List<Widget> cards, {
    required bool twoColumns,
  }) {
    if (!twoColumns) {
      return [
        for (final card in cards)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: card),
      ];
    }
    return [
      for (var i = 0; i < cards.length; i += 2)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards[i]),
              const SizedBox(width: 12),
              Expanded(
                child: i + 1 < cards.length
                    ? cards[i + 1]
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _rows(
    List<AchievementTrackData<T>> tracks, {
    bool hasBulkCollect = false,
    required bool twoColumns,
  }) => _buildCardLayout([
    for (final track in tracks)
      _tier(track, _active(track), hasBulkCollect: hasBulkCollect),
  ], twoColumns: twoColumns);

  Future<void> _handleCollectAll(List<AchievementTrackData<T>> ready) async {
    final onCollectAll = widget.onCollectAll;
    if (_collectingAll || onCollectAll == null || ready.isEmpty) return;
    setState(() => _collectingAll = true);
    try {
      await onCollectAll([for (final track in ready) _active(track)]);
    } finally {
      if (mounted) setState(() => _collectingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final available = widget.tracks.where((t) => t.tiers.isNotEmpty).toList();
    if (available.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('No achievements yet.')),
      );
    }
    final tracks = [...available]
      ..sort((a, b) {
        final p = _priority(a).compareTo(_priority(b));
        if (p != 0) return p;
        final progress = widget
            .progress(_active(b))
            .compareTo(widget.progress(_active(a)));
        return progress != 0
            ? progress
            : available.indexOf(a).compareTo(available.indexOf(b));
      });
    final selected = available.where((t) => t.id == _trackId).firstOrNull;
    final ready = tracks.where((t) => _priority(t) == 0).toList();
    final next = tracks.where((t) => _priority(t) == 1).toList();
    final collected = tracks.where((t) => _priority(t) == 2).toList();
    final showBulkCollect =
        selected == null && ready.length > 1 && widget.onCollectAll != null;
    final firstSection = ready.isNotEmpty
        ? 'Ready to collect'
        : next.isNotEmpty
        ? 'Next up'
        : 'Collected';
    final headerText =
        selected?.title ?? (widget.showTitle ? widget.title : firstSection);
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = !largeText && constraints.maxWidth >= 820;
        final stackActionsBelow =
            showBulkCollect && (largeText || constraints.maxWidth < 460);

        final collectAllButton = FilledButton(
          onPressed: _collectingAll ? null : () => _handleCollectAll(ready),
          style: FilledButton.styleFrom(
            minimumSize: Size(0, isWide ? 38 : 36),
            padding: EdgeInsets.symmetric(
              horizontal: isWide ? 15 : 14,
              vertical: isWide ? 8 : 7,
            ),
            shape: const StadiumBorder(),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: theme.textTheme.labelMedium?.copyWith(
              fontSize: isWide ? 13.5 : 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: _collectingAll
              ? SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onPrimary,
                  ),
                )
              : Text('Collect all (${ready.length})'),
        );

        final allTiersMenu = Semantics(
          button: true,
          container: true,
          child: PopupMenuButton<String>(
            tooltip: 'Browse all achievement tiers',
            onSelected: (id) => setState(() => _trackId = id),
            itemBuilder: (_) => [
              for (final t in available)
                PopupMenuItem(value: t.id, child: Text(t.title)),
            ],
            child: Container(
              constraints: BoxConstraints(minHeight: isWide ? 38 : 36),
              padding: EdgeInsets.symmetric(
                horizontal: isWide ? 13 : 12,
                vertical: isWide ? 8 : 7,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.view_list_outlined,
                    size: 16,
                    color: colors.onSurface,
                  ),
                  if (!largeText) ...[
                    const SizedBox(width: 6),
                    Text(
                      'All tiers',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: isWide ? 13.5 : 13,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (selected != null)
                  IconButton(
                    tooltip: 'All achievement tracks',
                    onPressed: () => setState(() => _trackId = null),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: Text(
                    headerText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: isWide ? 16.5 : 15.5,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                if (showBulkCollect && !stackActionsBelow) ...[
                  const SizedBox(width: 8),
                  collectAllButton,
                ],
                if (!stackActionsBelow) ...[
                  const SizedBox(width: 8),
                  allTiersMenu,
                ],
              ],
            ),
            if (stackActionsBelow) ...[
              const SizedBox(height: 8),
              Row(children: [collectAllButton, const Spacer(), allTiersMenu]),
            ],
            const SizedBox(height: 10),
            if (selected != null) ...[
              ..._buildCardLayout([
                for (final tier in selected.tiers) _tier(selected, tier),
              ], twoColumns: twoColumns),
            ] else ...[
              if (ready.isNotEmpty) ...[
                if (widget.showTitle)
                  _heading(context, 'Ready to collect', topPadding: 4),
                ..._rows(
                  ready,
                  hasBulkCollect: showBulkCollect,
                  twoColumns: twoColumns,
                ),
              ],
              if (next.isNotEmpty) ...[
                if (widget.showTitle || ready.isNotEmpty)
                  _heading(
                    context,
                    'Next up',
                    topPadding: ready.isNotEmpty ? 10 : 4,
                  ),
                ..._rows(next, twoColumns: twoColumns),
              ],
              if (collected.isNotEmpty) ...[
                if (widget.showTitle || ready.isNotEmpty || next.isNotEmpty)
                  _heading(
                    context,
                    'Collected',
                    topPadding: (ready.isNotEmpty || next.isNotEmpty) ? 10 : 4,
                  ),
                ..._rows(collected, twoColumns: twoColumns),
              ],
            ],
          ],
        );
      },
    );
  }
}

int activeAchievementTierIndex<T>(
  List<T> tiers,
  bool Function(T tier) isClaimed,
) {
  if (tiers.isEmpty) return 0;
  final activeIndex = tiers.indexWhere((tier) => !isClaimed(tier));
  return activeIndex < 0 ? tiers.length - 1 : activeIndex;
}
