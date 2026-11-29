import 'dart:typed_data';

import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/widgets/remote_image/remote_round_image.dart';
import 'package:buff_lisa/widgets/round_image/presentation/round_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const double _defaultExpandedHeight = 180;
const double _avatarDimension = 88;
// An 80 px image leaves room for the 86 px XP ring without changing the image
// bounds when progression data arrives.
const double _avatarImageRadius = 40;
const double _bottomContentSpacing = 12;

class CustomAvatarScaffold extends ConsumerStatefulWidget {
  const CustomAvatarScaffold({
    super.key,
    this.avatar = const AsyncData(null),
    this.remoteAvatar,
    required this.title,
    this.boxes,
    this.avatarBuilder,
    this.bottom,
    this.actions,
    this.toolbarHeight = kToolbarHeight,
    this.profileContentHeight = _avatarDimension,
    this.avatarEditAction,
    this.avatarEditTooltip = 'Edit profile',
    this.floatingActionButton,
    this.profileQuickViewBoxes,
    this.wideHeaderContext,
    this.wideStatsMaxWidth = 320,
    this.hasBackButton = true,
    required this.body,
  });

  final AsyncValue<Uint8List?> avatar;
  final RemoteImageReference? remoteAvatar;
  final Widget title;
  final Widget Function(Widget avatar)? avatarBuilder;
  final List<SliverToBoxAdapter>? boxes;
  final Widget body;
  final PreferredSizeWidget? bottom;
  final Widget? profileQuickViewBoxes;
  final Widget? wideHeaderContext;
  final double wideStatsMaxWidth;
  final List<Widget>? actions;
  final double toolbarHeight;
  final double profileContentHeight;
  final VoidCallback? avatarEditAction;
  final String avatarEditTooltip;
  final Widget? floatingActionButton;
  final bool hasBackButton;

  @override
  ConsumerState<CustomAvatarScaffold> createState() =>
      _CustomAvatarScaffoldState();
}

class _CustomAvatarScaffoldState extends ConsumerState<CustomAvatarScaffold>
    with TickerProviderStateMixin {
  ScrollController controller = ScrollController();

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Widget _buildAvatar() {
    final avatar = widget.remoteAvatar != null
        ? RemoteRoundImage(
            image: widget.remoteAvatar!,
            radius: _avatarImageRadius,
            progressive: true,
          )
        : RoundImage(imageCallback: widget.avatar, size: _avatarImageRadius);
    return widget.avatarBuilder?.call(avatar) ?? avatar;
  }

  @override
  Widget build(BuildContext context) {
    const double leftPadding = 16.0;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    final wideCardVerticalPadding = isWide ? 14.0 : 0.0;
    // SliverAppBar's expanded height includes its bottom widget.
    final avatarTopPadding = widget.toolbarHeight + 4;
    final bottomHeight = widget.bottom?.preferredSize.height ?? 0;
    final innerProfileHeight = widget.profileContentHeight.clamp(
      _avatarDimension,
      double.infinity,
    );
    final profileRowHeight = innerProfileHeight + wideCardVerticalPadding * 2;
    final contentHeight =
        avatarTopPadding +
        profileRowHeight +
        bottomHeight +
        _bottomContentSpacing;
    final expandedHeight =
        widget.bottom == null && contentHeight < _defaultExpandedHeight
        ? _defaultExpandedHeight
        : contentHeight;

    final headerBg = isWide
        ? colors.surface
        : (isLight ? colors.surfaceContainerLowest : colors.surfaceContainerLow);

    final canPop =
        widget.hasBackButton && (ModalRoute.of(context)?.canPop ?? false);
    final tabBar = widget.bottom == null
        ? null
        : isWide
        ? PreferredSize(
            preferredSize: widget.bottom!.preferredSize,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: widget.bottom!,
            ),
          )
        : widget.bottom;

    final scrollView = NestedScrollView(
      controller: controller,
      floatHeaderSlivers: true,
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        SliverAppBar(
          floating: true,
          automaticallyImplyLeading: widget.hasBackButton,
          leadingWidth: isWide && canPop ? 112 : (canPop ? 64 : null),
          leading: canPop
              ? (isWide
                    ? Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.arrow_back, size: 18),
                            label: const Text('Back'),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onSurface,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Center(
                          child: IconButton.filledTonal(
                            tooltip: 'Back',
                            style: IconButton.styleFrom(
                              backgroundColor: isLight
                                  ? colors.surfaceContainerHigh
                                  : colors.surfaceContainerHighest,
                              foregroundColor: colors.onSurface,
                              side: isLight
                                  ? null
                                  : BorderSide(
                                      color: colors.outlineVariant.withValues(
                                        alpha: 0.75,
                                      ),
                                    ),
                            ),
                            icon: const Icon(Icons.arrow_back_rounded),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ),
                      ))
              : null,
          actions: widget.actions,
          toolbarHeight: widget.toolbarHeight,
          expandedHeight: expandedHeight,
          centerTitle: canPop,
          title: widget.title,
          backgroundColor: headerBg,
          surfaceTintColor: Colors.transparent,
          flexibleSpace: FlexibleSpaceBar(
            background: SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: leftPadding,
                  top: avatarTopPadding,
                  right: 16,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    height: profileRowHeight,
                    child: isWide
                        ? Container(
                            width: double.infinity,
                            padding: EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: wideCardVerticalPadding,
                            ),
                            decoration: BoxDecoration(
                              color: isLight
                                  ? colors.surfaceContainerLowest
                                  : colors.surfaceContainer,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: colors.outlineVariant.withValues(
                                  alpha: isLight ? 0.65 : 0.72,
                                ),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                SizedBox.square(
                                  dimension: _avatarDimension,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    clipBehavior: Clip.none,
                                    children: [
                                      _buildAvatar(),
                                      if (widget.avatarEditAction != null)
                                        Positioned(
                                          right: -4,
                                          bottom: -4,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isLight
                                                    ? colors
                                                          .surfaceContainerLowest
                                                    : colors.surfaceContainer,
                                                width: 1.5,
                                              ),
                                            ),
                                            child: IconButton.filledTonal(
                                              tooltip: widget.avatarEditTooltip,
                                              onPressed:
                                                  widget.avatarEditAction,
                                              iconSize: 15,
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 28,
                                                    height: 28,
                                                  ),
                                              style: IconButton.styleFrom(
                                                backgroundColor:
                                                    colors.surfaceContainerHigh,
                                                foregroundColor:
                                                    colors.onSurface,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              icon: const Icon(Icons.edit),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 24),
                                if (widget.wideHeaderContext != null) ...[
                                  Expanded(child: widget.wideHeaderContext!),
                                  const SizedBox(width: 24),
                                  Container(
                                    width: 1,
                                    height: 52,
                                    color: colors.outlineVariant.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: widget.wideStatsMaxWidth,
                                    ),
                                    child:
                                        widget.profileQuickViewBoxes ??
                                        const SizedBox.shrink(),
                                  ),
                                ] else
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: widget.wideStatsMaxWidth,
                                    ),
                                    child:
                                        widget.profileQuickViewBoxes ??
                                        const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              SizedBox.square(
                                dimension: _avatarDimension,
                                child: Stack(
                                  alignment: Alignment.center,
                                  clipBehavior: Clip.none,
                                  children: [
                                    // Keep loose constraints so RoundImage's circular
                                    // background stays the same size as its image.
                                    _buildAvatar(),
                                    if (widget.avatarEditAction != null)
                                      Positioned(
                                        right: -4,
                                        bottom: -4,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: headerBg,
                                              width: 1.5,
                                            ),
                                          ),
                                          child: IconButton.filledTonal(
                                            tooltip: widget.avatarEditTooltip,
                                            onPressed: widget.avatarEditAction,
                                            iconSize: 15,
                                            constraints:
                                                const BoxConstraints.tightFor(
                                                  width: 28,
                                                  height: 28,
                                                ),
                                            style: IconButton.styleFrom(
                                              backgroundColor:
                                                  colors.surfaceContainerHigh,
                                              foregroundColor: colors.onSurface,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            icon: const Icon(Icons.edit),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.center,
                                  child:
                                      widget.profileQuickViewBoxes ??
                                      const SizedBox.shrink(),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
          bottom: tabBar,
        ),
        if (widget.boxes != null) ...widget.boxes!,
      ],
      body: widget.body,
    );

    return Scaffold(
      body: isWide
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: scrollView,
              ),
            )
          : scrollView,
      floatingActionButton: widget.floatingActionButton,
    );
  }
}
