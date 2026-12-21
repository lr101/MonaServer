import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/view_service.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:buff_lisa/widgets/group_selector/service/group_order_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

List<String> reorderGroupIds(
  List<String> orderedIds,
  int oldIndex,
  int newIndex,
) {
  final newOrder = List<String>.from(orderedIds);
  final item = newOrder.removeAt(oldIndex);
  newOrder.insert(newIndex, item);
  return newOrder;
}

final Animatable<double> _popoverFadeTween = Tween<double>(
  begin: 0.0,
  end: 1.0,
).chain(CurveTween(curve: Curves.easeOutCubic));

final Animatable<double> _popoverScaleTween = Tween<double>(
  begin: 0.96,
  end: 1.0,
).chain(CurveTween(curve: Curves.easeOutCubic));

class GroupFilterWidget extends ConsumerWidget {
  const GroupFilterWidget({
    super.key,
    this.showLabel = false,
    this.compact = false,
    this.iconOnly = false,
    this.showScopeToggle = false,
  });

  final bool showLabel;
  final bool compact;
  final bool iconOnly;
  final bool showScopeToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final orderedIds = ref.watch(groupActiveServiceProvider);
    final allGroupIds = ref.watch(groupOrderServiceProvider);
    final viewState = showScopeToggle
        ? ref.watch(viewServiceProvider)
        : ViewState.group;
    final isPersonal = showScopeToggle && viewState == ViewState.personal;
    final isFiltered =
        allGroupIds.isNotEmpty && orderedIds.length < allGroupIds.length;
    final hasActiveFilter = isPersonal || isFiltered || orderedIds.isEmpty;

    if (iconOnly) {
      final surface = isLight
          ? colors.surfaceContainerLowest
          : colors.surfaceContainerHigh;
      final tooltipMessage = isPersonal
          ? 'Map filter · Only my pins'
          : orderedIds.isEmpty
          ? 'Map filter · All groups hidden'
          : isFiltered
          ? 'Map filter · ${orderedIds.length} of ${allGroupIds.length} groups'
          : 'Map filter';
      return Semantics(
        button: true,
        label: tooltipMessage,
        child: Tooltip(
          message: tooltipMessage,
          child: Container(
            key: const ValueKey('map-filter-button'),
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: surface,
              border: Border.all(
                color: colors.outlineVariant.withValues(
                  alpha: isLight ? 0.65 : 0.80,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isLight ? 0.11 : 0.38),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: isLight ? 0.04 : 0.16),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _showFilterSheet(context),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      isPersonal
                          ? Icons.person_rounded
                          : orderedIds.isEmpty
                          ? Icons.visibility_off_outlined
                          : Icons.tune_rounded,
                      size: 20,
                      color: hasActiveFilter
                          ? colors.primaryOnSurface
                          : colors.onSurface,
                    ),
                    if (hasActiveFilter)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          key: const ValueKey('map-filter-active-dot'),
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: colors.primaryContainer,
                            border: Border.all(color: surface, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final avatarBg = showLabel
        ? (isLight
              ? colors.surfaceContainerLowest
              : colors.surfaceContainerHigh)
        : (isLight
              ? colors.surfaceContainerLowest
              : colors.surfaceContainerHigh);

    final content = (compact || showLabel)
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPersonal
                    ? Icons.person_rounded
                    : orderedIds.isEmpty
                    ? Icons.visibility_off_outlined
                    : Icons.tune_rounded,
                size: 18,
                color: colors.primaryOnSurface,
              ),
              const SizedBox(width: 6),
              Text(
                isPersonal
                    ? 'Mine'
                    : orderedIds.isEmpty
                    ? 'Hidden'
                    : isFiltered
                    ? 'Filter (${orderedIds.length})'
                    : 'Filter',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                  fontSize: compact ? 13 : 14,
                ),
              ),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (orderedIds.isEmpty)
                Icon(
                  Icons.visibility_off_outlined,
                  size: 18,
                  color: colors.onSurfaceVariant,
                )
              else
                SizedBox(
                  height: 26,
                  width: _calculateWidth(orderedIds.length, compact: compact),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      for (
                        int i = 0;
                        i < orderedIds.length &&
                            (i < (compact ? 2 : 3) ||
                                (!compact && orderedIds.length == 4));
                        i++
                      )
                        Positioned(
                          left: i * 11.0,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: avatarBg, width: 1.8),
                            ),
                            child: SmallProfilePicture.group(
                              groupId: orderedIds[i],
                              radius: 10,
                            ),
                          ),
                        ),
                      if (orderedIds.length > (compact ? 2 : 3) &&
                          (compact || orderedIds.length != 4))
                        Positioned(
                          left: (compact ? 2 : 3) * 11.0,
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.primary,
                              border: Border.all(color: avatarBg, width: 1.8),
                            ),
                            child: Center(
                              child: Text(
                                "+${orderedIds.length - (compact ? 2 : 3)}",
                                style: TextStyle(
                                  fontSize: 9,
                                  color: colors.onPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              SizedBox(width: showLabel ? 7 : 4),
              if (showLabel) ...[
                Text(
                  'Filter',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Icon(
                Icons.tune_rounded,
                size: showLabel ? 18 : 20,
                color: colors.primaryOnSurface,
              ),
            ],
          );

    if (showLabel) {
      return Tooltip(
        message: 'Filter groups',
        child: OutlinedButton(
          onPressed: () => _showFilterSheet(context),
          style: OutlinedButton.styleFrom(
            backgroundColor: isLight
                ? colors.surfaceContainerLowest
                : colors.surfaceContainerHigh,
            foregroundColor: colors.onSurface,
            minimumSize: const Size(0, 38),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            shape: const StadiumBorder(),
            side: BorderSide(
              color: colors.outlineVariant.withValues(
                alpha: isLight ? 0.72 : 0.75,
              ),
            ),
          ),
          child: content,
        ),
      );
    }

    return Tooltip(
      message: 'Filter groups',
      child: TextButton(
        onPressed: () => _showFilterSheet(context),
        style: TextButton.styleFrom(
          backgroundColor: compact
              ? colors.primary.withValues(alpha: isLight ? 0.16 : 0.20)
              : null,
          foregroundColor: colors.onSurface,
          minimumSize: Size(40, compact ? 38 : 40),
          padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 10),
          shape: StadiumBorder(
            side: compact
                ? BorderSide(
                    color: colors.primary.withValues(
                      alpha: isLight ? 0.42 : 0.48,
                    ),
                  )
                : BorderSide.none,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: content,
      ),
    );
  }

  double _calculateWidth(int count, {bool compact = false}) {
    if (count == 0) return 0;
    final maxAvatars = compact ? 2 : 3;
    final int visibleCount = count > maxAvatars ? (compact ? 3 : 4) : count;
    return 14 + visibleCount * 11.5;
  }

  void _showFilterSheet(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isWide = mediaSize.width >= 600;
    if (!isWide) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => RepaintBoundary(
          child: _FilterSheetContent(showScopeToggle: showScopeToggle),
        ),
      );
      return;
    }

    Rect? triggerRect;
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final topLeft = renderObject.localToGlobal(Offset.zero);
      triggerRect = topLeft & renderObject.size;
    }

    const popoverWidth = 380.0;
    const edgeMargin = 16.0;
    final alignRight = triggerRect != null
        ? triggerRect.center.dx >= mediaSize.width / 2
        : (iconOnly || !showScopeToggle);
    final defaultLeft = triggerRect != null
        ? (triggerRect.right - popoverWidth).clamp(
            edgeMargin,
            (mediaSize.width - popoverWidth - edgeMargin).clamp(
              edgeMargin,
              double.infinity,
            ),
          )
        : (alignRight
              ? (mediaSize.width - popoverWidth - edgeMargin).clamp(
                  edgeMargin,
                  double.infinity,
                )
              : 241.0);
    final topOffset = triggerRect != null
        ? (triggerRect.bottom + 10).clamp(
            edgeMargin,
            (mediaSize.height - 240).clamp(edgeMargin, double.infinity),
          )
        : 76.0;

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.14),
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 150),
      pageBuilder: (dialogContext, _, _) {
        return Stack(
          children: [
            Positioned(
              left: defaultLeft,
              top: topOffset,
              width: popoverWidth,
              child: RepaintBoundary(
                child: Material(
                  color: Colors.transparent,
                  child: _FilterSheetContent(
                    showScopeToggle: showScopeToggle,
                    isPopover: true,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, _, child) {
        if (reduceMotion) return child;
        return FadeTransition(
          opacity: animation.drive(_popoverFadeTween),
          child: ScaleTransition(
            scale: animation.drive(_popoverScaleTween),
            alignment: alignRight ? Alignment.topRight : Alignment.topLeft,
            child: child,
          ),
        );
      },
    );
  }
}

class _FilterSheetContent extends ConsumerStatefulWidget {
  const _FilterSheetContent({
    this.showScopeToggle = false,
    this.isPopover = false,
  });

  final bool showScopeToggle;
  final bool isPopover;

  @override
  ConsumerState<_FilterSheetContent> createState() =>
      _FilterSheetContentState();
}

class _FilterSheetContentState extends ConsumerState<_FilterSheetContent> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final orderedIds = ref.watch(groupOrderServiceProvider);
    final activeIds = ref.watch(groupActiveServiceProvider);
    final currentView = widget.showScopeToggle
        ? ref.watch(viewServiceProvider)
        : ViewState.group;
    final isPersonal =
        widget.showScopeToggle && currentView == ViewState.personal;
    final allSelected =
        orderedIds.isNotEmpty &&
        orderedIds.every((id) => activeIds.contains(id));

    return SafeArea(
      top: false,
      bottom: !widget.isPopover,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight:
              MediaQuery.sizeOf(context).height *
              (widget.isPopover ? 0.66 : 0.72),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: widget.isPopover
                ? (isLight
                      ? colors.surfaceContainerLowest
                      : colors.surfaceContainer)
                : colors.surfaceContainer,
            borderRadius: widget.isPopover
                ? BorderRadius.circular(22)
                : const BorderRadius.vertical(top: Radius.circular(28)),
            border: widget.isPopover
                ? Border.all(
                    color: colors.outlineVariant.withValues(
                      alpha: isLight ? 0.72 : 0.78,
                    ),
                  )
                : null,
            boxShadow: widget.isPopover
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isLight ? 0.16 : 0.48,
                      ),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isLight ? 0.06 : 0.24,
                      ),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          padding: widget.isPopover
              ? const EdgeInsets.fromLTRB(18, 16, 18, 16)
              : const EdgeInsets.fromLTRB(20, 10, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.isPopover) ...[
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.showScopeToggle
                              ? "Map filter"
                              : "Filter groups",
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isPersonal
                              ? "Showing only your pins across all groups"
                              : "Tap to toggle · drag to reorder",
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isPersonal) ...[
                    TextButton(
                      onPressed: allSelected
                          ? null
                          : () {
                              for (final groupId in orderedIds) {
                                ref
                                    .read(groupActiveServiceProvider.notifier)
                                    .toggle(groupId, true);
                              }
                            },
                      style: TextButton.styleFrom(
                        backgroundColor: allSelected
                            ? Colors.transparent
                            : colors.primary.withValues(
                                alpha: isLight ? 0.22 : 0.18,
                              ),
                        foregroundColor: allSelected
                            ? colors.onSurfaceVariant
                            : colors.primaryOnSurface,
                        disabledForegroundColor: colors.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(allSelected ? "All active" : "Select all"),
                    ),
                    const SizedBox(width: 6),
                  ],
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text("Done"),
                  ),
                ],
              ),
              if (widget.showScopeToggle) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: isLight
                        ? colors.surfaceContainerHigh
                        : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: colors.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _scopeOption(
                          context,
                          selected: currentView == ViewState.group,
                          icon: Icons.groups_rounded,
                          label: 'All groups',
                          onTap: () {
                            if (currentView != ViewState.group) {
                              ref
                                  .read(viewServiceProvider.notifier)
                                  .toggleViewState();
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _scopeOption(
                          context,
                          selected: currentView == ViewState.personal,
                          icon: Icons.person_rounded,
                          label: 'Only my pins',
                          onTap: () {
                            if (currentView != ViewState.personal) {
                              ref
                                  .read(viewServiceProvider.notifier)
                                  .toggleViewState();
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (isPersonal)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isLight
                        ? colors.surfaceContainerLow
                        : colors.surfaceContainerHigh.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: colors.outlineVariant.withValues(alpha: 0.65),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.person_pin_circle_rounded,
                        color: colors.primaryOnSurface,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Switch back to All groups to filter individual crews on the map.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ReorderableListView.builder(
                    key: const ValueKey('group_filter_reorder_list'),
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    itemCount: orderedIds.length,
                    proxyDecorator: (child, index, animation) {
                      return Material(
                        elevation: 6,
                        color: Colors.transparent,
                        shadowColor: Colors.black26,
                        borderRadius: BorderRadius.circular(16),
                        child: child,
                      );
                    },
                    onReorderItem: (oldIndex, newIndex) {
                      final newOrder = reorderGroupIds(
                        orderedIds,
                        oldIndex,
                        newIndex,
                      );
                      ref
                          .read(groupOrderServiceProvider.notifier)
                          .setList(newOrder);
                    },
                    itemBuilder: (context, index) {
                      final groupId = orderedIds[index];
                      final groupData = ref
                          .watch(groupMetadataProvider(groupId))
                          .value;

                      if (groupData == null) {
                        return SizedBox.shrink(key: ValueKey('empty_$groupId'));
                      }

                      final bool isActive = groupData.isActivated;

                      return Container(
                        key: ValueKey("${groupId}_group_filter_reorder_list"),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: isLight
                              ? colors.surfaceContainerLow
                              : colors.surfaceContainerHigh.withValues(
                                  alpha: isActive ? 0.9 : 0.45,
                                ),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: colors.outlineVariant.withValues(
                              alpha: isActive ? 0.85 : 0.55,
                            ),
                          ),
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          leading: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isActive
                                      ? colors.primaryContainer
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: isActive
                                        ? colors.primaryContainer
                                        : colors.outline,
                                    width: 1.8,
                                  ),
                                ),
                                child: isActive
                                    ? Icon(
                                        Icons.check_rounded,
                                        size: 14,
                                        color: colors.onPrimaryContainer,
                                      )
                                    : null,
                              ),
                              const SizedBox(width: 10),
                              Opacity(
                                opacity: isActive ? 1.0 : 0.55,
                                child: SmallProfilePicture.group(
                                  groupId: groupId,
                                  radius: 17,
                                ),
                              ),
                            ],
                          ),
                          title: Text(
                            groupData.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: isActive
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                          onTap: () => _toggleGroup(groupId, isActive),
                          trailing: ReorderableDragStartListener(
                            index: index,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: Icon(
                                  Icons.drag_indicator_rounded,
                                  size: 22,
                                  color: colors.onSurfaceVariant.withValues(
                                    alpha: 0.78,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scopeOption(
    BuildContext context, {
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final selectedBg = isLight
        ? colors.primary.withValues(alpha: 0.22)
        : colors.primary.withValues(alpha: 0.24);
    final selectedBorder = colors.primary.withValues(
      alpha: isLight ? 0.60 : 0.65,
    );
    final fg = selected
        ? (isLight ? const Color(0xFF7A4200) : colors.primary)
        : colors.onSurfaceVariant;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            border: selected
                ? Border.all(color: selectedBorder, width: 1.2)
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Signika',
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleGroup(String groupId, bool isActive) {
    ref.read(groupActiveServiceProvider.notifier).toggle(groupId, !isActive);
  }
}
