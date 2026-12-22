import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/app/lifecycle/sync_lifecycle.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/user_pins_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/repository/user_pins_repository.dart';
import 'package:buff_lisa/data/service/account_cleanup_service.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/group_user_list/presentation/user_groups.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Exercises the real session, HTTP, repository and sync providers against a
/// fake server with one group and one pin per account.
void main() {
  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dotenv.loadFromString(envString: 'API_HOST=http://localhost');
  });

  testWidgets('clearing the cache downloads everything again', (tester) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      app.server.syncWatermarks.clear();

      await app.global.clearCaches();
      await app.waitForAccount('alice');

      // An incremental sync would omit the pins that were just erased.
      expect(app.server.syncWatermarks, [null]);
      expect(app.container.read(globalDataServiceProvider).userId, 'alice');
      expect(app.storage.values['auth'], 'alice-token');

      await app.container.read(syncCoordinatorProvider).refresh();
      expect(app.server.syncWatermarks.last, isNotNull);
    });
  });

  testWidgets('clearing the cache offline recovers once online', (
    tester,
  ) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      app.server.offline = true;
      await app.global.clearCaches();
      await app.waitUntil(() => app.syncState == SyncState.failed);
      expect(app.username, isNull);

      app.server.offline = false;
      await app.container.read(syncCoordinatorProvider).refresh();
      await app.waitForAccount('alice');
      expect(app.server.syncWatermarks.last, isNull);
    });
  });

  testWidgets('switching accounts replaces all data', (tester) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      await app.global.logout();
      expect(await app.db.select(app.db.pinEntities).get(), isEmpty);
      await app.login('bob');
      await app.waitForAccount('bob');
      expect(app.server.syncWatermarks.last, isNull);
    });
  });

  testWidgets('sync fills a profile whose first load failed', (tester) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      await app.global.logout();
      app.server.offline = true;
      await app.login('bob');
      await app.waitUntil(() => app.syncState == SyncState.failed);
      expect(app.username, isNull);

      app.server.offline = false;
      await app.container.read(syncCoordinatorProvider).refresh();
      await app.waitForAccount('bob');
    });
  });

  testWidgets('a new login recovers by itself after an outage', (tester) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      await app.global.logout();
      app.server.offline = true;
      await app.login('bob');
      await app.waitUntil(() => app.syncState == SyncState.failed);
      app.server.offline = false;
      await app.waitForAccount('bob');
    });
  });

  testWidgets('unsynced groups are not presented as "no groups"', (
    tester,
  ) async {
    await _run(tester, child: const MaterialApp(home: UserGroups()), (
      app,
    ) async {
      app.server.offline = true;
      await app.waitUntil(() => app.syncState == SyncState.failed);
      await tester.pump();
      expect(find.text('No groups yet'), findsNothing);
      expect(find.text('Your groups could not be loaded.'), findsOneWidget);

      app.server
        ..offline = false
        ..withoutGroups = true;
      await tester.tap(find.text('Retry'));
      await app.waitUntil(() => app.syncState == SyncState.finished);
      await tester.pump();
      expect(find.text('No groups yet'), findsOneWidget);
    });
  });

  testWidgets('a login uses the access token it received', (tester) async {
    await _run(tester, (app) async {
      await app.waitForAccount('alice');
      await app.global.logout();
      app.server.refreshRequests = 0;
      await app.login('bob');
      await app.waitForAccount('bob');
      expect(app.server.refreshRequests, 0);
    });
  });

  testWidgets('a profile keeps retrying without a sync', (tester) async {
    await _run(tester, sync: false, (app) async {
      app.server.offline = true;
      app.container.listen(userServiceProvider('carol'), (_, _) {});
      await app.waitUntil(() => app.server.refreshRequests > 0);
      app.server.offline = false;
      await app.waitUntil(
        () =>
            app.container.read(userServiceProvider('carol')).value?.username ==
            'name-carol',
      );
    });
  });

  testWidgets('work from before a clear cannot write afterwards', (
    tester,
  ) async {
    await _run(tester, sync: false, (app) async {
      final before = app.container.read(accountSessionProvider);
      final oldProfiles = app.container.read(userPinsRepositoryProvider);
      await app.global.clearCaches();
      expect(before.isActive, isFalse);
      expect(app.container.read(accountSessionProvider).isActive, isTrue);

      await oldProfiles.put(
        UserPinsEntity(
          userId: 'alice',
          pins: const [],
          keepAlive: true,
          ttl: DateTime.now(),
          onlySession: false,
        ),
      );
      expect(await app.db.select(app.db.userPinsEntities).get(), isEmpty);
    });
  });

  testWidgets('a failed clear keeps the account usable', (tester) async {
    await _run(tester, sync: false, (app) async {
      app.platformCacheError = StateError('disk');
      await expectLater(app.global.clearCaches(), throwsStateError);
      expect(app.container.read(accountSessionProvider).isActive, isTrue);
      app.platformCacheError = null;
      await app.global.clearCaches();
      expect(app.container.read(accountSessionProvider).isActive, isTrue);
    });
  });

  testWidgets('logout during a clear stays signed out', (tester) async {
    await _run(tester, sync: false, (app) async {
      final clear = app.global.clearCaches();
      final logout = app.global.logout();
      await Future.wait([clear, logout]);
      expect(app.container.read(accountSessionProvider).isActive, isFalse);
      expect(app.container.read(globalDataServiceProvider).userId, isNull);
      expect(app.global.cleanupRequired, isFalse);
    });
  });
}

Future<void> _run(
  WidgetTester tester,
  Future<void> Function(_App app) body, {
  bool sync = true,
  Widget child = const SizedBox(),
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final server = _Server();
  await tester.runAsync(
    () => http.runWithClient(() async {
      final app = _App(server, prefs);
      try {
        if (sync) {
          app.container.listen(currentUserProvider, (_, _) {});
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: app.container,
              child: AppSyncLifecycle(child: child),
            ),
          );
        }
        await body(app);
      } finally {
        await tester.pumpWidget(const SizedBox());
        app.container.dispose();
        await app.db.close();
      }
    }, () => MockClient(server.handle)),
  );
}

class _App {
  _App(this.server, SharedPreferences prefs) {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        driftRepoProvider.overrideWithValue(db),
        clearPlatformCachesProvider.overrideWithValue(() async {
          if (platformCacheError case final error?) throw error;
        }),
        secureStorageProvider.overrideWithValue(storage),
        globalDataOnceProvider.overrideWithValue(
          const GlobalDataDto(
            userId: 'alice',
            refreshToken: 'alice-token',
            cameras: [],
          ),
        ),
      ],
    );
  }

  final _Server server;
  final db = AppDatabase(NativeDatabase.memory());
  final storage = _Storage();
  Object? platformCacheError;
  late final ProviderContainer container;

  GlobalDataService get global =>
      container.read(globalDataServiceProvider.notifier);
  String? get username => container.read(currentUserProvider).value?.username;
  SyncState get syncState => container.read(syncingServiceProvider);

  Future<void> login(String userId) => global.updateData(
    TokenResponseDto(
      accessToken: 'access-$userId',
      refreshToken: '$userId-token',
      userId: userId,
    ),
    userId,
  );

  Future<void> waitForAccount(String userId) async {
    await waitUntil(
      () => syncState == SyncState.finished && username == 'name-$userId',
    );
    final pins = await container.read(pinRepositoryProvider).getAll();
    expect(pins.map((pin) => pin.pinId), ['pin-$userId']);
    final profile = await container
        .read(userPinsRepositoryProvider)
        .get(userId);
    expect(profile?.pins, ['pin-$userId']);
  }

  Future<void> waitUntil(bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out: user=$username sync=$syncState');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}

class _Server {
  bool offline = false;
  bool withoutGroups = false;
  int refreshRequests = 0;
  final syncWatermarks = <String?>[];
  String _user = '';

  http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  Map<String, Object?> get _pin => {
    'id': 'pin-$_user',
    'latitude': 1.0,
    'longitude': 2.0,
    'creationDate': '2026-01-01T00:00:00Z',
    'creationUser': _user,
    'groupId': 'group-$_user',
  };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    final query = request.url.queryParameters;
    if (path.endsWith('/public/refresh')) {
      refreshRequests++;
      if (offline) return http.Response('unavailable', 503);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      _user = body['userId'] as String;
      return _json({
        'accessToken': 'access-$_user',
        'refreshToken': '$_user-token',
        'userId': _user,
      });
    }
    final bearer = request.headers['Authorization'] ?? '';
    if (bearer.contains('access-')) _user = bearer.split('access-').last;
    final user = RegExp(r'/users/(\w+)$').firstMatch(path)?.group(1);
    if (offline) return http.Response('unavailable', 503);
    if (user != null) {
      return _json({'userId': user, 'username': 'name-$user'});
    }
    if (path.endsWith('/sync')) {
      final lastSeen = query['lastSeen'];
      syncWatermarks.add(lastSeen);
      return _json({
        'deletedPins': <Object>[],
        'groupUpdates': [
          if (!withoutGroups)
            {
              'group': {'id': 'group-$_user', 'name': 'Group', 'visibility': 0},
              'pinsAdded': [if (lastSeen == null) _pin],
            },
        ],
      });
    }
    if (path.endsWith('/gallery/photos')) {
      return _json({
        'items': [
          {
            'pin': _pin,
            'photo': {
              'id': 'pin-$_user',
              'pinId': 'pin-$_user',
              'contributorId': _user,
              'contributorUsername': 'name-$_user',
              'observedAt': '2026-01-01T00:00:00Z',
              'isOriginal': true,
            },
          },
        ],
      });
    }
    if (path.endsWith('/pins')) {
      return _json({
        'items': [if (query['updatedAfter'] == null) _pin],
        'deleted': <Object>[],
      });
    }
    return http.Response('not found', 404);
  }
}

class _Storage implements ISecureStorage {
  final values = {
    'userId': 'alice',
    'auth': 'alice-token',
    'username': 'alice',
  };
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async =>
      values[key] = value;
  @override
  Future<void> delete({required String key}) async => values.remove(key);
}
