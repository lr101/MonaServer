import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/geo_json_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

class MapFocusPinNotifier extends Notifier<PinEntity?> {
  @override
  PinEntity? build() {
    // A selected pin belongs to the account that selected it.
    watchSession(ref);
    return null;
  }

  void focus(PinEntity pin) => state = pin;

  void clear() => state = null;
}

final mapFocusPinProvider = NotifierProvider<MapFocusPinNotifier, PinEntity?>(
  MapFocusPinNotifier.new,
);

/// Compact map-side preview card shown when a pin marker is selected.
///
/// The pin's artwork photo is displayed on the selected map marker itself so
/// this card stays uncluttered and uses the full width for title, description,
/// presence status, location/author metadata, and actions.
class SelectedPinCard extends ConsumerWidget {
  const SelectedPinCard({
    super.key,
    required this.pin,
    required this.onOpenDetails,
    required this.onClose,
  });

  final PinEntity pin;
  final VoidCallback onOpenDetails;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final groupName = ref.watch(groupMetadataProvider(pin.groupId)).value?.name;
    final authorName = pin.creator.isEmpty
        ? pin.contributorUsername
        : ref.watch(userByIdUsernameProvider(pin.creator)).value ??
              pin.contributorUsername;
    final pinLike = ref.watch(likeServiceProvider(pin.entryId));
    final likes = pinLike.value?.likeCount;
    final likedByUser = pinLike.value?.likedByUser ?? false;
    final userId = ref.watch(
      globalDataServiceProvider.select((data) => data.userId),
    );
    final areaName = ref.watch(zoomGidProvider.select((gid) => gid.$2))?.trim();
    final rawTitle = pin.title?.trim();
    final rawDesc = pin.description?.trim();
    final title = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (rawDesc != null && rawDesc.isNotEmpty)
        ? rawDesc
        : (groupName != null && groupName.isNotEmpty)
        ? groupName
        : 'Sticker pin';
    final descriptionPreview =
        (rawTitle != null &&
            rawTitle.isNotEmpty &&
            rawDesc != null &&
            rawDesc.isNotEmpty &&
            rawDesc != rawTitle)
        ? rawDesc
        : null;
    final showGroupSubtitle =
        groupName != null && groupName.isNotEmpty && groupName != title;
    final trimmedAuthor = authorName?.trim();
    final age = _formatRelativeAge(pin.creationDate);

    return Material(
      key: const ValueKey('selected-pin-card'),
      color: isLight ? colors.surfaceContainerLowest : colors.surfaceContainer,
      elevation: isLight ? 8 : 6,
      shadowColor: Colors.black.withValues(alpha: isLight ? 0.16 : 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isLight ? 0.65 : 0.72),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      if (descriptionPreview != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          descriptionPreview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox.square(
                  dimension: 28,
                  child: IconButton(
                    tooltip: 'Close preview',
                    onPressed: onClose,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      backgroundColor: colors.surfaceContainerHigh,
                      foregroundColor: colors.onSurfaceVariant,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (pin.isGone)
                  Container(
                    key: const ValueKey('selected-pin-gone-badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 13,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Marked gone',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (showGroupSubtitle)
                  _MetaChip(
                    icon: Icons.groups_outlined,
                    label: groupName,
                    color: colors.primaryOnSurface,
                    fontWeight: FontWeight.w600,
                  ),
                if (trimmedAuthor != null && trimmedAuthor.isNotEmpty)
                  _MetaChip(
                    icon: Icons.person_outline_rounded,
                    label: trimmedAuthor,
                    color: colors.onSurfaceVariant,
                  ),
                _MetaChip(
                  icon: Icons.schedule_rounded,
                  label: age,
                  color: colors.onSurfaceVariant,
                ),
                if (areaName != null && areaName.isNotEmpty)
                  _MetaChip(
                    icon: Icons.place_outlined,
                    label: areaName,
                    color: colors.onSurfaceVariant,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    onPressed: onOpenDetails,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.photo_outlined, size: 17),
                    label: const Text(
                      'View details',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (pin.groupId.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 2,
                    child: OutlinedButton.icon(
                      onPressed: () => context.pushNamed(
                        'groupOverview',
                        pathParameters: {'id': pin.groupId},
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: const StadiumBorder(),
                        foregroundColor: colors.onSurface,
                      ),
                      icon: const Icon(Icons.groups_outlined, size: 16),
                      label: const Text(
                        'Open group',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                Tooltip(
                  message: likedByUser ? 'Unlike' : 'Like',
                  child: OutlinedButton.icon(
                    onPressed: userId == null || !pinLike.hasValue
                        ? null
                        : () {
                            ref
                                .read(likeServiceProvider(pin.entryId).notifier)
                                .addLike(
                                  pin.creator,
                                  CreateLikeDto(
                                    userId: userId,
                                    like: !likedByUser,
                                  ),
                                );
                          },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: const StadiumBorder(),
                      foregroundColor: likedByUser
                          ? const Color(0xFFE53935)
                          : colors.onSurface,
                    ),
                    icon: Icon(
                      likedByUser
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 16,
                    ),
                    label: Text('${likes ?? 0}'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatRelativeAge(DateTime date) {
    final difference = DateTime.now().difference(date);
    if (difference.inMinutes < 1) return 'Just now';
    if (difference.inHours < 1) return '${difference.inMinutes}m ago';
    if (difference.inDays < 1) return '${difference.inHours}h ago';
    if (difference.inDays < 7) return '${difference.inDays}d ago';
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.color,
    this.fontWeight,
  });

  final IconData icon;
  final String label;
  final Color color;
  final FontWeight? fontWeight;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: color, fontWeight: fontWeight);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}
