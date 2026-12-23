import 'dart:async';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/widgets/custom_scaffold/presentation/custom_scaffold.dart';
import 'package:buff_lisa/widgets/tiles/presentation/group_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

class GroupSearch extends ConsumerStatefulWidget {
  const GroupSearch({super.key});

  @override
  ConsumerState<GroupSearch> createState() => _GroupSearchState();
}

class _GroupSearchState extends ConsumerState<GroupSearch> {
  late final _pagingController = PagingController<int, GroupEntity>(
    getNextPageKey: (state) => !state.hasFetched
        ? 0
        : state.pages.last.length < _pageSize
        ? null
        : state.keys.last + 1,
    fetchPage: updatePage,
  );

  final _textEditController = TextEditingController();

  static const int _pageSize = 40;

  Timer? _debounceTimer;

  String searchText = "";

  @override
  void initState() {
    super.initState();
    _textEditController.addListener(listener);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _pagingController.dispose();
    _textEditController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    return CustomScaffold<GroupEntity>(
      maxWidth: 652,
      toolbarHeight: isWide ? 72 : 60,
      title: SizedBox(
        height: 44,
        child: SearchBar(
          controller: _textEditController,
          hintText: 'Search groups…',
          backgroundColor: WidgetStatePropertyAll(
            isLight ? colors.surfaceContainerLowest : colors.surfaceContainer,
          ),
          elevation: WidgetStatePropertyAll(isLight ? 1 : 0),
          shadowColor: WidgetStatePropertyAll(
            Colors.black.withValues(alpha: 0.08),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: colors.outlineVariant.withValues(alpha: 0.75)),
          ),
          leading: Icon(Icons.search_rounded, color: colors.onSurfaceVariant),
          trailing: searchText.isEmpty
              ? null
              : <Widget>[
                  Tooltip(
                    message: 'Clear search',
                    child: IconButton(
                      onPressed: () => _textEditController.clear(),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
        ),
      ),
      boxes: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text(
            searchText.trim().isEmpty ? 'Discover groups' : 'Search results',
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
      listBuilder: (context, item, index) => GroupTile(
        groupDto: item,
        onTap: () => context.pushNamed(
          'groupOverview',
          pathParameters: {"id": item.groupId},
        ),
      ),
      pagingController: _pagingController,
    );
  }

  Future<List<GroupEntity>> updatePage(int pageKey) async {
    final groups = await _fetchPage(pageKey);
    if (!mounted) return [];
    if (groups == null) throw Exception("Groups could not be fetched");
    return groups.items.map((e) {
      registerGroupImageUrls(ref, e);
      return GroupEntity.fromGroupDto(e, true, false);
    }).toList();
  }

  Future<GroupsSyncDto?> _fetchPage(int pageKey) async {
    final api = ref.read(groupApiProvider);
    try {
      // The list response already contains signed thumbnail URLs. Reuse them
      // through the shared image registry instead of issuing one URL
      // resolution request per visible row.
      return await _requestPage(api, pageKey, withImages: true);
    } catch (_) {
      // Image signing is an optional optimization. Keep search usable when
      // object storage is unavailable, and let visible rows resolve through
      // the normal cache-aware image path instead.
      if (!mounted) return null;
      return await _requestPage(api, pageKey, withImages: false);
    }
  }

  Future<GroupsSyncDto?> _requestPage(
    GroupsApi api,
    int pageKey, {
    required bool withImages,
  }) {
    return api.getGroupsByIds(
      search: _textEditController.text,
      withUser: false,
      userId: ref.read(globalDataServiceProvider).userId,
      page: pageKey,
      size: _pageSize,
      withImages: withImages,
    );
  }

  void listener() {
    if (_textEditController.text != searchText) {
      final wasEmpty = searchText.isEmpty;
      searchText = _textEditController.text;
      if (wasEmpty != searchText.isEmpty && mounted) {
        setState(() {});
      }
      if (_debounceTimer?.isActive ?? false) {
        _debounceTimer?.cancel();
      }
      _debounceTimer = Timer(const Duration(seconds: 1), () {
        _pagingController.refresh();
      });
    }
  }
}
