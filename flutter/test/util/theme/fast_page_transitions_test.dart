import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/navigation/presentation/navigation_pages.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/util/theme/presentation/fast_page_transitions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'FastPageTransitionsBuilder disables secondary transition and animates incoming route',
    (tester) async {
      const builder = FastPageTransitionsBuilder();
      expect(builder.delegatedTransition, isNull);
      expect(builder.transitionDuration, const Duration(milliseconds: 200));
      expect(
        builder.reverseTransitionDuration,
        const Duration(milliseconds: 160),
      );

      final theme = const MaterialTheme(TextTheme()).light();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(body: Text('Details')),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Details'), findsOneWidget);
      expect(find.byType(FadeTransition), findsWidgets);
      expect(find.byType(SlideTransition), findsWidgets);

      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);
    },
  );

  testWidgets(
    'FastPageTransitionsBuilder bypasses animation for reduced motion',
    (tester) async {
      final theme = const MaterialTheme(TextTheme()).dark();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(body: Text('Instant')),
                    ),
                  );
                },
                child: const Text('Go'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Instant'), findsOneWidget);
      expect(find.byType(SlideTransition), findsNothing);
    },
  );

  testWidgets(
    'NavigationPages skips mounting unvisited intermediate pages during multi-hop transitions',
    (tester) async {
      var middleBuilds = 0;
      var selected = 0;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return NavigationPages(
                selectedIndex: selected,
                children: [
                  const Text('Tab 0'),
                  Builder(
                    builder: (_) {
                      middleBuilds++;
                      return const Text('Tab 1');
                    },
                  ),
                  const Text('Tab 2'),
                ],
              );
            },
          ),
        ),
      );

      expect(middleBuilds, 0);

      // Jump from Tab 0 -> Tab 2 across Tab 1: Tab 1 must never mount.
      update(() => selected = 2);
      await tester.pumpAndSettle();
      expect(middleBuilds, 0);
      expect(find.text('Tab 2'), findsOneWidget);

      // Visiting Tab 1 directly mounts it normally.
      update(() => selected = 1);
      await tester.pumpAndSettle();
      expect(middleBuilds, greaterThan(0));
      expect(find.text('Tab 1'), findsOneWidget);
    },
  );

  testWidgets('MapLocationAnimator jumps immediately on Duration.zero', (
    tester,
  ) async {
    final controller = AnimationController(
      duration: const Duration(milliseconds: 320),
      vsync: tester,
    );
    addTearDown(controller.dispose);

    LatLng? lastMove;
    double? lastZoom;
    var completed = false;
    final animator = MapLocationAnimator(
      controller: controller,
      move: (center, zoom) {
        lastMove = center;
        lastZoom = zoom;
      },
      onComplete: (_, _) => completed = true,
    );
    addTearDown(animator.dispose);

    const dest = LatLng(48.137, 11.576);
    animator.animate(
      currentCenter: const LatLng(0, 0),
      currentZoom: 5,
      destination: dest,
      destinationZoom: 14,
      duration: Duration.zero,
    );

    expect(lastMove, dest);
    expect(lastZoom, 14);
    expect(completed, isTrue);
    expect(controller.isAnimating, isFalse);
  });
}
