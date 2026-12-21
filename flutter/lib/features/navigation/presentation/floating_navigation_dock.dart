import 'dart:ui' show SemanticsRole;

import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

const navigationTransitionDuration = Duration(milliseconds: 220);
const navigationDockHeight = 64.0;
const navigationDockMargin = 12.0;

/// Shared horizontal bounds for the dock and its attached map tray.
double navigationDockWidth(double availableWidth) {
  final margin = ((availableWidth - 252) / 2).clamp(0.0, 16.0);
  return (availableWidth - margin * 2).clamp(0.0, 420.0);
}

const navigationDestinations = <(IconData, IconData, String)>[
  (Icons.group_outlined, Icons.group, 'Groups'),
  (Icons.camera_alt_outlined, Icons.camera_alt, 'Camera'),
  (Icons.map_outlined, Icons.map, 'Map'),
  (Icons.dynamic_feed_outlined, Icons.dynamic_feed, 'Feed'),
  (Icons.person_outline, Icons.person, 'Profile'),
];

/// Only the capsule paints or intercepts input; its surrounding overlay is clear.
class FloatingNavigationDock extends StatelessWidget {
  const FloatingNavigationDock({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : navigationTransitionDuration;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = navigationDockWidth(constraints.maxWidth);
        final padding = width >= 252 ? 6.0 : 0.0;
        final innerWidth = width - padding * 2;
        final expansion = (innerWidth - navigationDestinations.length * 48)
            .clamp(0.0, 16.0);
        final itemWidth =
            (innerWidth - expansion) / navigationDestinations.length;
        return Center(
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isLight ? 0.13 : 0.56,
                    ),
                    blurRadius: isLight ? 18 : 22,
                    offset: const Offset(0, 4),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isLight ? 0.06 : 0.46,
                    ),
                    blurRadius: isLight ? 4 : 12,
                    offset: Offset(0, isLight ? -1 : -4),
                  ),
                ],
              ),
              child: Material(
                key: const ValueKey('floating-navigation-dock'),
                color: isLight
                    ? colors.surfaceContainerLowest
                    : colors.surfaceContainerHighest,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(32),
                  side: BorderSide(
                    color: isLight
                        ? colors.outlineVariant.withValues(alpha: 0.85)
                        : Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: width,
                  height: navigationDockHeight,
                  child: Semantics(
                    role: SemanticsRole.tabBar,
                    label: 'Main navigation',
                    child: RepaintBoundary(
                      child: Stack(
                        children: [
                          Positioned(
                            left: padding,
                            top: 6,
                            bottom: 6,
                            width: itemWidth + expansion,
                            child: TweenAnimationBuilder<double>(
                              duration: duration,
                              curve: Curves.easeOutCubic,
                              tween: Tween<double>(
                                end: selectedIndex * itemWidth,
                              ),
                              builder: (context, dx, child) =>
                                  Transform.translate(
                                    offset: Offset(dx, 0),
                                    child: child,
                                  ),
                              child: DecoratedBox(
                                key: const ValueKey('floating-dock-indicator'),
                                decoration: BoxDecoration(
                                  color: isLight
                                      ? (Theme.of(context)
                                                .navigationBarTheme
                                                .indicatorColor ??
                                            colors.primary.withValues(
                                              alpha: 0.30,
                                            ))
                                      : const Color(0xFF3E2B14),
                                  border: isLight
                                      ? null
                                      : Border.all(
                                          color: colors.primary.withValues(
                                            alpha: 0.45,
                                          ),
                                        ),
                                  borderRadius: BorderRadius.circular(28),
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: padding),
                            child: Row(
                              children: [
                                for (
                                  var index = 0;
                                  index < navigationDestinations.length;
                                  index++
                                )
                                  AnimatedContainer(
                                    duration: duration,
                                    curve: Curves.easeOutCubic,
                                    width:
                                        itemWidth +
                                        (index == selectedIndex
                                            ? expansion
                                            : 0),
                                    height: navigationDockHeight,
                                    child: Semantics(
                                      role: SemanticsRole.tab,
                                      selected: index == selectedIndex,
                                      label: navigationDestinations[index].$3,
                                      onTap: () => onDestinationSelected(index),
                                      excludeSemantics: true,
                                      child: Tooltip(
                                        message:
                                            navigationDestinations[index].$3,
                                        excludeFromSemantics: true,
                                        child: InkWell(
                                          excludeFromSemantics: true,
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                          onTap: () =>
                                              onDestinationSelected(index),
                                          child: Center(
                                            child: TweenAnimationBuilder<double>(
                                              duration: duration,
                                              curve: Curves.easeOutCubic,
                                              tween: Tween<double>(
                                                end: index == selectedIndex
                                                    ? 1.0
                                                    : 24.0 / 28.0,
                                              ),
                                              builder: (context, scale, child) {
                                                final normalized =
                                                    index == selectedIndex
                                                    ? scale
                                                    : scale * (28.0 / 24.0);
                                                return Transform.scale(
                                                  scale: normalized,
                                                  child: child,
                                                );
                                              },
                                              child: Icon(
                                                index == selectedIndex
                                                    ? navigationDestinations[index]
                                                          .$2
                                                    : navigationDestinations[index]
                                                          .$1,
                                                size: index == selectedIndex
                                                    ? 28
                                                    : 24,
                                                color: index == selectedIndex
                                                    ? colors.primaryOnSurface
                                                    : colors.onSurface
                                                          .withValues(
                                                            alpha: isLight
                                                                ? 0.82
                                                                : 0.88,
                                                          ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
