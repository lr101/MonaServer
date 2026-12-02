import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/features/group_overview/presentation/group_pin_builder.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker_content.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

class GroupPinSettings extends ConsumerWidget {
  const GroupPinSettings({super.key, required this.group});
  final GroupEntity group;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupImage = ref
        .watch(groupProfilePictureSmallByIdProvider(group.groupId))
        .value;
    return ref
        .watch(groupPinDesignCatalogProvider(group.groupId))
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => TextButton(
            onPressed: () =>
                ref.invalidate(groupPinDesignCatalogProvider(group.groupId)),
            child: const Text('Retry pin appearance'),
          ),
          data: (catalog) {
            final earned =
                catalog?.designs
                    .where((d) => d.style.value != 'classic')
                    .toList() ??
                <GroupPinDesignDto>[];
            if (earned.isEmpty) {
              final theme = Theme.of(context);
              final colors = theme.colorScheme;
              final isLight = theme.brightness == Brightness.light;
              return Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: 36,
                            height: 42,
                            child: PinMarkerImage(
                              isGone: false,
                              image: groupImage == null
                                  ? ColoredBox(
                                      color: colors.surfaceContainerHigh,
                                      child: Icon(
                                        Icons.groups_rounded,
                                        size: 16,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    )
                                  : Image.memory(
                                      groupImage,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Pin appearance',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(
                                alpha: isLight ? 0.16 : 0.22,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colors.primary,
                                    border: Border.all(
                                      color: isLight
                                          ? const Color(0xFF8A4B00)
                                          : colors.onPrimary,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Classic · Active',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: isLight
                                        ? const Color(0xFF8A4B00)
                                        : colors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Collect group achievement rewards to unlock pin colors and shapes.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => Navigator.of(context).maybePop(),
                          style: TextButton.styleFrom(
                            foregroundColor: isLight
                                ? const Color(0xFF8A4B00)
                                : colors.primary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(
                            Icons.emoji_events_outlined,
                            size: 18,
                          ),
                          label: const Text('View group achievements'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final selected =
                earned
                    .where((d) => d.style.value == group.pinStyle)
                    .firstOrNull ??
                earned.first;
            var revision = catalog!.revision;
            return GroupPinBuilder(
              key: ValueKey('${group.groupId}-${catalog.revision}'),
              groupImage: groupImage,
              initial: MapPinDesign.fromDto(selected),
              unlocked: [
                for (final d in earned) MapPinDesign.forStyle(d.style.value),
              ],
              onSave: (design) async {
                final session = ref.read(accountSessionProvider);
                final saved = await ref
                    .read(groupPinDesignsApiProvider)
                    .updateGroupPinDesignCatalog(
                      group.groupId,
                      UpdateGroupPinDesignCatalogDto(
                        design: design.toDto(),
                        expectedRevision: revision,
                      ),
                    );
                if (!session.isActive) return;
                revision = saved?.revision ?? revision;
                final error = await ref
                    .read(userGroupServiceProvider.notifier)
                    .updateGroup(
                      group
                          .copyWith(pinStyle: design.style)
                          .toUpdateGroupDto(null),
                      group.groupId,
                    );
                if (error != null) throw StateError(error);
                if (!session.isActive) return;
                ref.invalidate(groupPinDesignCatalogProvider(group.groupId));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Pin appearance saved')),
                  );
                }
              },
            );
          },
        );
  }
}
