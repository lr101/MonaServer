import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/navigation/presentation/floating_navigation_dock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _DesktopRailShellScope extends InheritedWidget {
  const _DesktopRailShellScope({required super.child});

  static bool hasAncestor(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesktopRailShellScope>() !=
      null;

  @override
  bool updateShouldNotify(covariant _DesktopRailShellScope oldWidget) => false;
}

/// Keeps the desktop NavigationRail persistent across pushed drill-down routes
/// while leaving phone layouts (< 600 px) untouched.
class DesktopRailShell extends ConsumerWidget {
  const DesktopRailShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 600;
    if (!wide) return child;
    final selectedIndex = ref.watch(navigationStateProvider);
    final colors = Theme.of(context).colorScheme;
    return _DesktopRailShellScope(
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DesktopNavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) {
                ref.read(navigationStateProvider.notifier).setIndex(index);
                final router = GoRouter.of(context);
                if (router.canPop() ||
                    GoRouterState.of(context).matchedLocation != '/home') {
                  context.goNamed('home');
                }
              },
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _DesktopNavigationRail extends StatefulWidget {
  const _DesktopNavigationRail({
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  State<_DesktopNavigationRail> createState() => _DesktopNavigationRailState();
}

class _DesktopNavigationRailState extends State<_DesktopNavigationRail> {
  bool _railCollapsed = false;

  @override
  Widget build(BuildContext context) {
    final canExpand = MediaQuery.sizeOf(context).width >= 900;
    final expandedRail = canExpand && !_railCollapsed;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final activeColor = isLight ? const Color(0xFF9A5B00) : colors.primary;
    final activePillBg = isLight
        ? colors.primary.withValues(alpha: 0.28)
        : const Color(0xFF3E2B14);

    return RepaintBoundary(
      child: ColoredBox(
        color: colors.surfaceContainerLowest,
        child: SafeArea(
          child: NavigationRail(
            selectedIndex: widget.selectedIndex,
            onDestinationSelected: widget.onDestinationSelected,
            extended: expandedRail,
            minWidth: expandedRail ? 216 : 72,
            minExtendedWidth: 216,
            useIndicator: !expandedRail,
            indicatorColor: expandedRail ? null : activePillBg,
            indicatorShape: const StadiumBorder(),
            selectedIconTheme: IconThemeData(color: activeColor, size: 22),
            unselectedIconTheme: IconThemeData(
              color: colors.onSurfaceVariant,
              size: 22,
            ),
            selectedLabelTextStyle: TextStyle(
              fontFamily: 'Signika',
              fontSize: expandedRail ? 15 : 12,
              fontWeight: FontWeight.w700,
              color: activeColor,
            ),
            unselectedLabelTextStyle: TextStyle(
              fontFamily: 'Signika',
              fontSize: expandedRail ? 15 : 12,
              fontWeight: FontWeight.w500,
              color: colors.onSurfaceVariant,
            ),
            labelType: expandedRail
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            backgroundColor: colors.surfaceContainerLowest,
            leading: canExpand
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
                    child: SizedBox(
                      width: expandedRail ? 192 : null,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (expandedRail) ...[
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: isLight
                                    ? Border.all(
                                        color: colors.outlineVariant.withValues(
                                          alpha: 0.6,
                                        ),
                                      )
                                    : null,
                              ),
                              padding: const EdgeInsets.all(2),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/icon/logo-rounded-corners.png',
                                  width: 26,
                                  height: 26,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                'Stick-It',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 20,
                                ),
                              ),
                            ),
                          ],
                          IconButton(
                            tooltip: expandedRail
                                ? 'Collapse navigation'
                                : 'Expand navigation',
                            icon: Icon(
                              expandedRail ? Icons.menu_open : Icons.menu,
                            ),
                            onPressed: () => setState(
                              () => _railCollapsed = !_railCollapsed,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
            scrollable: true,
            destinations: [
              for (final destination in navigationDestinations)
                if (expandedRail)
                  NavigationRailDestination(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    icon: SizedBox(
                      width: 192,
                      height: 44,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Icon(
                              destination.$1,
                              size: 22,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                destination.$3,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Signika',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    selectedIcon: Container(
                      width: 192,
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: activePillBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        children: [
                          Icon(destination.$2, size: 22, color: activeColor),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              destination.$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Signika',
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: activeColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    label: const SizedBox.shrink(),
                  )
                else
                  NavigationRailDestination(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    icon: Icon(destination.$1),
                    selectedIcon: Icon(destination.$2),
                    label: Text(destination.$3),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps the page subtree in place while switching navigation for the window.
class AdaptiveNavigation extends StatefulWidget {
  const AdaptiveNavigation({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.child,
    this.backgroundColor,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget child;
  final Color? backgroundColor;

  @override
  State<AdaptiveNavigation> createState() => _AdaptiveNavigationState();
}

class _AdaptiveNavigationState extends State<AdaptiveNavigation> {
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final hasShellRail = _DesktopRailShellScope.hasAncestor(context);
    final showInlineRail = wide && !hasShellRail;
    final media = MediaQuery.of(context);
    final showDock = !wide && media.viewInsets.bottom == 0;
    final contentBottomInset = showDock
        ? media.padding.bottom + navigationDockHeight + navigationDockMargin * 2
        : media.padding.bottom;
    return Scaffold(
      backgroundColor: widget.backgroundColor,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showInlineRail) ...[
                _DesktopNavigationRail(
                  selectedIndex: widget.selectedIndex,
                  onDestinationSelected: widget.onDestinationSelected,
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Theme.of(context).colorScheme.outlineVariant
                      .withValues(alpha: 0.7),
                ),
              ],
              Expanded(
                key: const ValueKey('navigation-content'),
                child: Builder(
                  builder: (context) {
                    final contentMedia = MediaQuery.of(context);
                    return MediaQuery(
                      data: contentMedia.copyWith(
                        padding: contentMedia.padding.copyWith(
                          bottom: contentBottomInset,
                        ),
                      ),
                      child: widget.child,
                    );
                  },
                ),
              ),
            ],
          ),
          if (showDock)
            Positioned(
              left: 0,
              right: 0,
              bottom: media.padding.bottom + navigationDockMargin,
              child: FloatingNavigationDock(
                selectedIndex: widget.selectedIndex,
                onDestinationSelected: widget.onDestinationSelected,
              ),
            ),
        ],
      ),
    );
  }
}
