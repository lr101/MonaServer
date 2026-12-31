import 'package:buff_lisa/app/lifecycle/sync_lifecycle.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/widgets/custom_scaffold/presentation/custom_scaffold.dart';
import 'package:buff_lisa/widgets/tiles/presentation/group_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:material_ui/material_ui.dart';

class UserGroups extends ConsumerStatefulWidget {
  const UserGroups({super.key});

  @override
  ConsumerState<UserGroups> createState() => _UserGroupsState();
}

class _UserGroupsState extends ConsumerState<UserGroups> {
  late final PagingController<int, GroupEntity> _pagingController;

  @override
  void initState() {
    super.initState();
    final initial =
        ref.read(orderedGroupsProvider).value ??
        ref.read(userGroupServiceProvider).value?.toList();
    _pagingController = PagingController<int, GroupEntity>(
      value: initial == null
          ? null
          : PagingState(pages: [initial], keys: const [0], hasNextPage: false),
      getNextPageKey: (_) => null,
      fetchPage: (_) => <GroupEntity>[],
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final latest =
          ref.read(orderedGroupsProvider).value ??
          ref.read(userGroupServiceProvider).value?.toList() ??
          const <GroupEntity>[];
      updatePage(latest);
    });
  }

  @override
  void dispose() {
    _pagingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      orderedGroupsProvider,
      (_, next) => updatePage(next.value ?? []),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    return CustomScaffold<GroupEntity>(
      maxWidth: 1040,
      gridColumnsBuilder: (width) => width >= 720 ? 2 : 1,
      gridMainAxisExtent: 102,
      title: Row(
        children: [
          const Flexible(
            child: Text(
              'Your groups',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 10),
          if (ref.watch(orderedGroupsProvider).value case final groups?)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: isLight ? 0.28 : 0.26),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${groups.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isLight ? const Color(0xFF8A4F00) : colors.primary,
                ),
              ),
            ),
        ],
      ),
      actions: isWide
          ? [
              OutlinedButton.icon(
                onPressed: () => context.pushNamed('groupSearch'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: const StadiumBorder(),
                  side: BorderSide(color: colors.outlineVariant),
                  foregroundColor: colors.onSurface,
                ),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Find groups'),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: FilledButton.icon(
                  onPressed: () => context.pushNamed('groupCreate'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Create group'),
                ),
              ),
            ]
          : [
              IconButton.filledTonal(
                tooltip: 'Find groups',
                onPressed: () => context.pushNamed('groupSearch'),
                style: IconButton.styleFrom(
                  backgroundColor: colors.surfaceContainerHigh,
                  foregroundColor: colors.onSurface,
                ),
                icon: const Icon(Icons.search_rounded),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Tooltip(
                  message: 'Create group',
                  child: FilledButton.icon(
                    onPressed: () => context.pushNamed('groupCreate'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      shape: const StadiumBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Create'),
                  ),
                ),
              ),
            ],
      listBuilder: (context, item, index) => GroupTile(
        groupDto: item,
        inGrid: isWide,
        onTap: () => openGroupOverview(item),
      ),
      emptyState: !ref.watch(initialSyncCompleteProvider)
          ? const _GroupsNotLoaded()
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'No groups yet',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Join a public crew or start your own group to share stickers on the map.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () =>
                                    context.pushNamed('groupSearch'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  shape: const StadiumBorder(),
                                ),
                                icon: const Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                ),
                                label: const Text('Find groups'),
                              ),
                              FilledButton.icon(
                                onPressed: () =>
                                    context.pushNamed('groupCreate'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  shape: const StadiumBorder(),
                                ),
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('Create group'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
      pagingController: _pagingController,
    );
  }

  void updatePage(List<GroupEntity> groups) {
    _pagingController.cancel();
    _pagingController.value = PagingState(
      pages: [groups],
      keys: const [0],
      hasNextPage: false,
    );
  }

  void openGroupOverview(GroupEntity group) {
    context.pushNamed('groupOverview', pathParameters: {"id": group.groupId});
  }
}

class _GroupsNotLoaded extends ConsumerWidget {
  const _GroupsNotLoaded();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failed = ref.watch(syncingServiceProvider) == SyncState.failed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
      child: Center(
        child: failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Your groups could not be loaded.'),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => ref
                        .read(syncCoordinatorProvider)
                        .refresh()
                        .catchError((Object error, StackTrace stack) {
                          reportFailure(FailureSite.sync, error, stack);
                        }),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Retry'),
                  ),
                ],
              )
            : const CircularProgressIndicator(semanticsLabel: 'Loading groups'),
      ),
    );
  }
}
