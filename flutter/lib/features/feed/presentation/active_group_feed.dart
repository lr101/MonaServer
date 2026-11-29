import 'package:buff_lisa/features/pin/data/pin_entries.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/custom_feed.dart';
import 'package:buff_lisa/widgets/group_selector/presentation/group_filter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ActiveGroupFeed extends ConsumerStatefulWidget {
  const ActiveGroupFeed({super.key});

  @override
  ConsumerState<ActiveGroupFeed> createState() => _ActiveGroupFeedState();
}

class _ActiveGroupFeedState extends ConsumerState<ActiveGroupFeed>
    with AutomaticKeepAliveClientMixin {
  @override
  Widget build(BuildContext context) {
    super.build(context);

    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final theme = Theme.of(context);

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.viewport(0.5),
        slivers: [
          SliverAppBar(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            floating: true,
            snap: true,
            automaticallyImplyLeading: false,
            flexibleSpace: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 1040 : 552),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Feed',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const GroupFilterWidget(showLabel: true),
                    ],
                  ),
                ),
              ),
            ),
          ),

          SliverPadding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom,
            ),
            sliver: CustomFeed(pinProvider: activePinEntriesProvider),
          ),
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
