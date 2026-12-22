import 'dart:async';

import 'package:buff_lisa/core/sync/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inactive sessions do not start sync', () async {
    var runs = 0;
    final coordinator = SyncCoordinator(
      sync: (_) async {
        runs++;
      },
    );
    addTearDown(coordinator.dispose);
    await coordinator.refresh();
    await coordinator.resume();
    expect(runs, 0);
  });

  test(
    'session activation starts once and concurrent triggers share a run',
    () async {
      var runs = 0;
      final finish = Completer<void>();
      final coordinator = SyncCoordinator(
        sync: (_) {
          runs++;
          return finish.future;
        },
      );
      addTearDown(coordinator.dispose);
      final session = Object();
      final first = coordinator.setSession(session);
      final manual = coordinator.refresh();
      final resume = coordinator.resume();
      await Future<void>.delayed(Duration.zero);
      expect(runs, 1);
      finish.complete();
      await Future.wait([first, manual, resume]);
      await coordinator.setSession(session);
      expect(runs, 1);
    },
  );

  test(
    'resume cooldown limits attempts while manual refresh bypasses it',
    () async {
      var now = DateTime.utc(2026);
      var runs = 0;
      final coordinator = SyncCoordinator(
        sync: (_) async {
          runs++;
        },
        now: () => now,
      );
      addTearDown(coordinator.dispose);
      await coordinator.setSession(Object());
      await coordinator.resume();
      expect(runs, 1);
      await coordinator.refresh();
      expect(runs, 2);
      now = now.add(const Duration(minutes: 1));
      await coordinator.resume();
      expect(runs, 3);
    },
  );

  test(
    'replacement sessions wait for old work and revoke its follow-up guard',
    () async {
      final finish = Completer<void>();
      final guards = <bool Function()>[];
      final coordinator = SyncCoordinator(
        sync: (guard) {
          guards.add(guard);
          return guards.length == 1 ? finish.future : Future<void>.value();
        },
      );
      addTearDown(coordinator.dispose);
      final old = coordinator.setSession(Object());
      await Future<void>.delayed(Duration.zero);
      final next = coordinator.setSession(Object());
      expect(guards.single(), isFalse);
      expect(guards, hasLength(1));
      finish.complete();
      await Future.wait([old, next]);
      expect(guards, hasLength(2));
      expect(guards.last(), isTrue);
    },
  );

  testWidgets('a failed sync is retried until it succeeds', (tester) async {
    var runs = 0;
    final coordinator = SyncCoordinator(
      retryDelays: const [Duration(seconds: 1), Duration(seconds: 2)],
      sync: (_) async {
        if (++runs < 3) throw StateError('offline');
      },
    );
    addTearDown(coordinator.dispose);
    await expectLater(coordinator.setSession(Object()), throwsStateError);
    await tester.pump(const Duration(seconds: 1));
    expect(runs, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(runs, 3);
    await tester.pump(const Duration(minutes: 5));
    expect(runs, 3);
  });

  testWidgets('retries are bounded and end with the session', (tester) async {
    var runs = 0;
    final coordinator = SyncCoordinator(
      retryDelays: const [Duration(seconds: 1)],
      sync: (_) async {
        runs++;
        throw StateError('offline');
      },
    );
    addTearDown(coordinator.dispose);
    await expectLater(coordinator.setSession(Object()), throwsStateError);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 5));
    expect(runs, 2);
    await expectLater(coordinator.refresh(), throwsStateError);
    await coordinator.setSession(null);
    await tester.pump(const Duration(minutes: 5));
    expect(runs, 3);
  });

  test('logout cancels a queued session and prevents further work', () async {
    final finish = Completer<void>();
    var runs = 0;
    final coordinator = SyncCoordinator(
      sync: (_) {
        runs++;
        return finish.future;
      },
    );
    addTearDown(coordinator.dispose);
    final old = coordinator.setSession(Object());
    await Future<void>.delayed(Duration.zero);
    final next = coordinator.setSession(Object());
    await coordinator.setSession(null);
    finish.complete();
    await Future.wait([old, next]);
    await coordinator.refresh();
    expect(runs, 1);
  });

  test('failure is observable and a later manual request can retry', () async {
    var runs = 0;
    final coordinator = SyncCoordinator(
      sync: (_) async {
        if (runs++ == 0) throw StateError('offline');
      },
    );
    addTearDown(coordinator.dispose);
    await expectLater(coordinator.setSession(Object()), throwsStateError);
    await coordinator.resume();
    expect(runs, 1);
    await coordinator.refresh();
    expect(runs, 2);
  });

  test(
    'disposal revokes active work and prevents queued replacements',
    () async {
      final finish = Completer<void>();
      var runs = 0;
      late bool Function() isCurrent;
      final coordinator = SyncCoordinator(
        sync: (guard) {
          runs++;
          isCurrent = guard;
          return finish.future;
        },
      );
      final old = coordinator.setSession(Object());
      await Future<void>.delayed(Duration.zero);
      final next = coordinator.setSession(Object());
      coordinator.dispose();
      expect(isCurrent(), isFalse);
      finish.complete();
      await Future.wait([old, next]);
      await coordinator.setSession(Object());
      expect(runs, 1);
    },
  );

  testWidgets(
    'periodic sync runs regularly while foregrounded and online, and pauses when hidden or offline',
    (tester) async {
      var runs = 0;
      final coordinator = SyncCoordinator(
        periodicInterval: const Duration(minutes: 2),
        sync: (_) async {
          runs++;
        },
      );
      addTearDown(coordinator.dispose);

      await coordinator.setSession(Object());
      expect(runs, 1);

      await tester.pump(const Duration(minutes: 2));
      expect(runs, 2);

      await tester.pump(const Duration(minutes: 2));
      expect(runs, 3);

      // Backgrounding pauses periodic ticks.
      coordinator.setForeground(false);
      await tester.pump(const Duration(minutes: 6));
      expect(runs, 3);

      // Returning to foreground re-arms periodic ticks.
      coordinator.setForeground(true);
      await tester.pump(const Duration(minutes: 2));
      expect(runs, 4);

      // Going offline pauses periodic ticks; coming back online syncs immediately.
      await coordinator.setOnline(false);
      await tester.pump(const Duration(minutes: 6));
      expect(runs, 4);

      await coordinator.setOnline(true);
      expect(runs, 5);
    },
  );

  testWidgets(
    'reconnecting after offline triggers an immediate sync even after retries stop',
    (tester) async {
      var runs = 0;
      var fail = true;
      final coordinator = SyncCoordinator(
        retryDelays: const [Duration(seconds: 1)],
        sync: (_) async {
          runs++;
          if (fail) throw StateError('offline');
        },
      );
      addTearDown(coordinator.dispose);

      await expectLater(coordinator.setSession(Object()), throwsStateError);
      await tester.pump(const Duration(seconds: 1));
      expect(runs, 2);

      // Retries are now exhausted.
      await tester.pump(const Duration(minutes: 5));
      expect(runs, 2);

      // Platform reports offline, then internet comes back.
      await coordinator.setOnline(false);
      fail = false;
      await coordinator.setOnline(true);
      expect(runs, 3);
    },
  );

  testWidgets(
    'queued offline uploads retry automatically until the outbox empties',
    (tester) async {
      var runs = 0;
      final coordinator = SyncCoordinator(
        retryDelays: const [],
        pendingRetryDelays: const [
          Duration(seconds: 15),
          Duration(seconds: 30),
        ],
        sync: (_) async {
          runs++;
        },
      );
      addTearDown(coordinator.dispose);

      await coordinator.setSession(Object());
      expect(runs, 1);

      // Offline pin enqueued while app stays open.
      coordinator.setHasPendingUploads(true);
      await tester.pump(const Duration(seconds: 15));
      expect(runs, 2);

      // Still pending -> backs off to 30s.
      await tester.pump(const Duration(seconds: 29));
      expect(runs, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(runs, 3);

      // Once outbox empties, pending retries stop.
      coordinator.setHasPendingUploads(false);
      await tester.pump(const Duration(minutes: 5));
      expect(runs, 3);
    },
  );
}
