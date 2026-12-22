import 'package:buff_lisa/data/entity/user_entity.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/like_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/achievement/presentation/user_achievements_tab.dart';
import 'package:buff_lisa/features/pin/data/pin_entries.dart';
import 'package:buff_lisa/features/profile/data/profile_tab_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/features/progression/domain/xp_level_progress.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/custom_scaffold/presentation/custom_avatar_scaffold.dart';
import 'package:buff_lisa/widgets/image_grid/presentation/image_grid.dart';
import 'package:buff_lisa/widgets/slivers/season_tile.dart';
import 'package:buff_lisa/widgets/tiles/presentation/batch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class UserProfile extends ConsumerStatefulWidget {
  const UserProfile({super.key});

  @override
  ConsumerState<UserProfile> createState() => _UserProfileState();
}

class _UserProfileState extends ConsumerState<UserProfile>
    with TickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: ProfileTab.values.length,
      initialIndex: ref.read(profileTabProvider).index,
      vsync: this,
    );
    _tabController.addListener(_syncSelectedTab);
  }

  void _syncSelectedTab() {
    if (_tabController.indexIsChanging) return;
    final tab = ProfileTab.values[_tabController.index];
    if (ref.read(profileTabProvider) != tab) {
      ref.read(profileTabProvider.notifier).select(tab);
    }
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_syncSelectedTab)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ProfileTab>(profileTabProvider, (_, tab) {
      if (_tabController.index != tab.index)
        _tabController.animateTo(tab.index);
    });
    final userId = ref.watch(userIdProvider);
    final currentUser = ref.watch(currentUserProvider);

    final xp = ref.watch(userXpProvider(userId)).value;
    final progress = xp == null ? null : XpLevelProgress.fromDto(xp);
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    return CustomAvatarScaffold(
      avatarBuilder: progress == null
          ? null
          : (avatar) => UserXpAvatarIndicator(
              progress: progress,
              avatar: avatar,
              radius: 40,
            ),
      remoteAvatar: RemoteImageReference(
        kind: RemoteImageKind.user,
        id: userId,
      ),
      avatarEditAction: () => context.pushNamed("profileSettings"),
      title: _buildTitle(currentUser),
      actions: _buildActions(context),
      profileQuickViewBoxes: _buildQuickStats(userId),
      wideHeaderContext: _buildWideHeaderContext(currentUser, progress),
      bottom: TabBar(
        controller: _tabController,
        isScrollable: isWide,
        tabAlignment: isWide ? TabAlignment.start : TabAlignment.fill,
        padding: EdgeInsets.zero,
        labelPadding: EdgeInsets.symmetric(horizontal: isWide ? 16 : 8),
        labelStyle: TextStyle(
          fontFamily: 'Signika',
          fontSize: isWide ? 15 : 14,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: TextStyle(
          fontFamily: 'Signika',
          fontSize: isWide ? 15 : 14,
          fontWeight: FontWeight.w500,
        ),
        tabs: const [
          Tab(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.grid_on_rounded, size: 17),
                SizedBox(width: 6),
                Text('Pins'),
              ],
            ),
          ),
          Tab(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.emoji_events_outlined, size: 18),
                SizedBox(width: 6),
                Text('Achievements'),
              ],
            ),
          ),
        ],
      ),
      boxes: _buildDetailList(currentUser),
      body: TabBarView(
        controller: _tabController,
        children: [
          ImageGrid(
            pinProvider: profileGridEntriesProvider(userId),
            header: isWide ? null : _buildBioHeader(currentUser),
            onRefresh: () => ref
                .read(photoLibraryProvider)
                .refreshGallery(PhotoScope(userId: userId)),
          ),
          const UserAchievementsTab(),
        ],
      ),
    );
  }

  Widget _buildTitle(AsyncValue<UserEntity?> currentUser) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            currentUser.value?.username ?? "",
            style: const TextStyle(fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 10),
        if (currentUser.value?.selectedBatch != null)
          GestureDetector(
            child: Batch(
              batchId: currentUser.value!.selectedBatch!,
              fontSize: 10,
              colorOverride: currentUser.value!.selectedBatchColor,
            ),
            onTap: () =>
                _tabController.animateTo(ProfileTab.achievements.index),
          ),
      ],
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return [
      Padding(
        padding: const EdgeInsets.only(right: 16),
        child: IconButton.filledTonal(
          tooltip: "Settings",
          onPressed: () => context.pushNamed("settings"),
          style: IconButton.styleFrom(
            backgroundColor: colors.surfaceContainerHigh,
            foregroundColor: colors.onSurface,
          ),
          icon: const Icon(Icons.settings_outlined),
        ),
      ),
    ];
  }

  Widget _buildQuickStats(String userId) {
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    return Row(
      mainAxisAlignment: isWide
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.spaceEvenly,
      children: [
        Consumer(
          builder: (context, ref, _) {
            final sticks = ref.watch(
              profileGridEntriesProvider(userId).select(
                (pins) => pins.hasValue
                    ? countUniqueContributedSticks(pins.value!)
                    : null,
              ),
            );
            return _statItem(
              sticks == 1 ? "Pin" : "Pins",
              sticks?.toString() ?? "---",
              isWide: isWide,
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            final groups = ref.watch(
              userGroupServiceProvider.select((value) => value.value?.length),
            );
            final loaded =
                groups != 0 || ref.watch(initialSyncCompleteProvider);
            return _statItem(
              groups == 1 ? "Group" : "Groups",
              loaded ? groups?.toString() ?? "---" : "---",
              isWide: isWide,
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            final likeCount = ref.watch(
              userLikeServiceProvider(userId)
                  .select((value) => value.value?.likeCount),
            );
            return _statItem(
              likeCount == 1 ? "Like" : "Likes",
              likeCount?.toString() ?? "-",
              isWide: isWide,
            );
          },
        ),
      ],
    );
  }

  Widget _statItem(String label, String value, {bool isWide = false}) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: isWide ? 24 : 20,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: isWide ? 14 : 12.5,
            fontWeight: FontWeight.w500,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget? _buildWideHeaderContext(
    AsyncValue<UserEntity?> currentUser,
    XpLevelProgress? progress,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final description = currentUser.value?.description?.trim();
    final hasBio = description != null && description.isNotEmpty;
    if (!hasBio) return null;
    return Text(
      description,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        fontSize: 15,
        color: colors.onSurface,
        height: 1.4,
      ),
    );
  }

  Widget? _buildBioHeader(AsyncValue<UserEntity?> currentUser) {
    final theme = Theme.of(context);
    final description = currentUser.value?.description?.trim();
    if (description == null || description.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
      child: Text(
        description,
        softWrap: true,
        maxLines: 10,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          height: 1.4,
        ),
      ),
    );
  }

  List<SliverToBoxAdapter> _buildDetailList(
    AsyncValue<UserEntity?> currentUser,
  ) {
    return [
      if (currentUser.value?.bestSeason != null)
        SliverToBoxAdapter(
          child: SeasonTile(bestSeason: currentUser.value!.bestSeason!),
        ),
    ];
  }
}
