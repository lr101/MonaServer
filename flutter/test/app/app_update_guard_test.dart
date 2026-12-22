import 'dart:async';

import 'package:buff_lisa/app/update/app_update_guard.dart';
import 'package:buff_lisa/app/update/app_update_source.dart';
import 'package:buff_lisa/app/update/app_update_source_native.dart'
    show PlayStoreUpdateSource;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSource implements AppUpdateSource {
  final controller = StreamController<void>.broadcast();
  bool available = false;
  int checks = 0;
  int applied = 0;

  @override
  String get message => 'New version';
  @override
  String get actionLabel => 'Reload now';
  @override
  Stream<void> get onAvailable => controller.stream;
  @override
  Future<void> check() async {
    checks++;
    if (available) controller.add(null);
  }

  @override
  Future<void> apply() async => applied++;
  @override
  void dispose() => unawaited(controller.close());
}

void main() {
  late _FakeSource source;
  late DateTime now;
  late GoRouter router;

  setUp(() {
    source = _FakeSource();
    now = DateTime(2026);
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: TextField(autofocus: true)),
        ),
        GoRoute(path: '/second', builder: (_, _) => const Text('second')),
      ],
    );
    addTearDown(router.dispose);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (_, child) => AppUpdateGuard(
          createSource: () => source,
          now: () => now,
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> resume(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  final popup = find.text('Update available');

  testWidgets('stays hidden without an update', (tester) async {
    await pump(tester);
    expect(source.checks, 1);
    expect(popup, findsNothing);
  });

  testWidgets('offers an update that survives navigation and applies it', (
    tester,
  ) async {
    source.available = true;
    await pump(tester);
    expect(popup, findsOneWidget);

    router.go('/second');
    await tester.pumpAndSettle();
    expect(popup, findsOneWidget);

    await tester.tap(find.text('Reload now'));
    await tester.pumpAndSettle();
    expect(source.applied, 1);
    expect(popup, findsNothing);
  });

  testWidgets('later silences the popup until the snooze ends', (tester) async {
    await pump(tester);
    source.controller.add(null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(source.applied, 0);

    source.controller.add(null);
    await tester.pumpAndSettle();
    expect(popup, findsNothing);

    now = now.add(AppUpdateGuard.snooze);
    source.controller.add(null);
    await tester.pumpAndSettle();
    expect(popup, findsOneWidget);
  });

  testWidgets('back closes the popup before the route', (tester) async {
    await pump(tester);
    unawaited(router.push<void>('/second'));
    await tester.pumpAndSettle();
    source.controller.add(null);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popup, findsNothing);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('checks again on resume, at most once per interval', (
    tester,
  ) async {
    await pump(tester);
    await resume(tester);
    expect(source.checks, 1);
    now = now.add(AppUpdateGuard.checkInterval);
    source.available = true;
    await resume(tester);
    expect(source.checks, 2);
    expect(popup, findsOneWidget);
  });

  group('Google Play source', () {
    const updates = MethodChannel('de.ffuf.in_app_update/methods');
    late List<String> calls;

    void mockPlay(WidgetTester tester, {required int availability}) {
      calls = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(updates, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method != 'checkForUpdate') return null;
        return {
          'updateAvailability': availability,
          'immediateAllowed': true,
          'flexibleAllowed': true,
          'installStatus': 0,
          'packageName': 'test',
          'updatePriority': 0,
        };
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          updates,
          null,
        ),
      );
    }

    Future<void> pumpPlay(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => AppUpdateGuard(child: child!),
          home: const Scaffold(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('opens the Play update only after the user agrees', (
      tester,
    ) async {
      mockPlay(tester, availability: 2);
      await pumpPlay(tester);
      expect(calls, ['checkForUpdate']);
      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(calls, ['checkForUpdate', 'performImmediateUpdate']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('does not prompt when the app is current', (tester) async {
      mockPlay(tester, availability: 1);
      await pumpPlay(tester);
      expect(calls, ['checkForUpdate']);
      expect(popup, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    test('exists only on Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(createAppUpdateSource(), isNull);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(createAppUpdateSource(), isA<PlayStoreUpdateSource>());
    });
  });
}
