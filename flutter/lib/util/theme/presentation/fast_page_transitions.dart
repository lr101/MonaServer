import 'package:material_ui/material_ui.dart';

/// Lightweight GPU-composited route transition that avoids Flutter's default
/// [ZoomPageTransitionsBuilder] full-screen `saveLayer` and secondary-route
/// scaling over heavy layers like `FlutterMap`.
class FastPageTransitionsBuilder extends PageTransitionsBuilder {
  const FastPageTransitionsBuilder();

  static const Duration kTransitionDuration = Duration(milliseconds: 200);
  static const Duration kReverseTransitionDuration = Duration(
    milliseconds: 160,
  );

  static final Animatable<double> _fadeTween = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  static final Animatable<Offset> _slideTween = Tween<Offset>(
    begin: const Offset(0.0, 0.025),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Duration get transitionDuration => kTransitionDuration;

  @override
  Duration get reverseTransitionDuration => kReverseTransitionDuration;

  /// Explicitly disables secondary-route transitions so underlying routes
  /// (such as the live map) are never re-rasterized or `saveLayer`-scaled
  /// while another route pushes on top.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return FadeTransition(
      opacity: animation.drive(_fadeTween),
      child: SlideTransition(
        position: animation.drive(_slideTween),
        child: RepaintBoundary(child: child),
      ),
    );
  }
}
