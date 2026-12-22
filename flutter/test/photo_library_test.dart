import 'dart:async';

import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/pin_photo_history_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';

PinPhotoDto photo(String id, {String pinId = 'pin'}) => PinPhotoDto(
  id: id,
  pinId: pinId,
  contributorId: 'alice',
  contributorUsername: 'Alice',
  observedAt: DateTime.utc(2026, 1, id == pinId ? 1 : 2),
  isOriginal: id == pinId,
  image: 'https://images.test/$id?signature=one',
);
PinEntity get pin => PinEntity(
  pinId: 'pin',
  latitude: 0,
  longitude: 0,
  creator: 'alice',
  groupId: 'group',
  creationDate: DateTime.utc(2026),
  ttl: DateTime.utc(2026),
  lastSynced: DateTime.utc(2026),
  onlySession: false,
);
void main() {
  late AppDatabase db;
  late PinPhotoHistoryRepository histories;
  late PinRepository pins;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    histories = PinPhotoHistoryRepository(db);
    pins = PinRepository(db);
  });
  tearDown(() async {
    histories.dispose();
    await db.close();
  });
  PhotoLibrary library({
    required Future<GalleryPhotoPage> Function(PhotoScope, String?) fetch,
    Future<List<PinPhotoDto>> Function(String)? history,
    Future<Map<String, PinPhotoDto?>> Function(List<String>)? resolve,
    void Function(String, List<PinPhotoDto>)? publish,
    void Function(Iterable<String>)? revokePinUrls,
    IPinRepository? pinStore,
    List<Duration> retryDelays = const [],
  }) => PhotoLibrary(
    galleryRetryDelays: retryDelays,
    histories: histories,
    pins: pinStore ?? pins,
    fetchPage: fetch,
    fetchHistory: history ?? (_) async => [photo('pin'), photo('update')],
    resolvePhotos: resolve ?? (_) async => {},
    publish: publish ?? (_, _) {},
    revokePinUrls: revokePinUrls,
  );
  test('gallery reaches the network when local hydration fails', () async {
    final owner = library(
      pinStore: _UnreadablePins(db),
      fetch: (_, _) async =>
          GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('pin'))]),
    );
    addTearDown(owner.dispose);
    final subscription = owner.watchGallery(const PhotoScope(userId: 'alice'));
    final loaded = await subscription
        .firstWhere((s) => s.loaded)
        .timeout(const Duration(seconds: 3));
    expect(loaded.photos.single.id, 'pin');
    expect(loaded.error, isNull);
  });

  test(
    'group denial purges remote photos even when cache reads fail',
    () async {
      var denied = false;
      final revoked = <String>{};
      final owner = library(
        pinStore: _UnreadablePins(db),
        revokePinUrls: revoked.addAll,
        fetch: (_, _) async {
          if (denied) throw ApiException(403, 'denied');
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
          );
        },
      );
      addTearDown(owner.dispose);
      const userScope = PhotoScope(userId: 'alice');
      await owner.refreshGallery(userScope);
      expect(owner.entries(userScope), hasLength(1));
      denied = true;
      await owner.refreshGallery(const PhotoScope(groupId: 'group'));
      expect(owner.entries(userScope), isEmpty);
      expect(owner.history('pin'), isEmpty);
      expect(revoked, contains('pin'));
    },
  );

  test(
    'group denial removes unhydrated cached photos across restart',
    () async {
      await pins.put(pin);
      await histories.putMultiple({
        'pin': [photo('pin')],
      });
      final owner = library(
        pinStore: _UnreadablePins(db),
        fetch: (_, _) async => throw ApiException(403, 'denied'),
      );
      addTearDown(owner.dispose);
      await owner.refreshGallery(const PhotoScope(groupId: 'group'));
      final restored = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
      );
      addTearDown(restored.dispose);
      await restored.hydrate();
      expect(restored.entries(const PhotoScope(userId: 'alice')), isEmpty);
      expect(restored.history('pin'), isEmpty);
    },
  );

  test('cache write failures do not interrupt gallery pagination', () async {
    final owner = library(
      pinStore: _UnwritablePins(db),
      fetch: (_, cursor) async => cursor == null
          ? GalleryPhotoPage(
              items: [GalleryPhotoRecord(pin, photo('pin'))],
              nextCursor: 'next',
            )
          : GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('update'))]),
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(userId: 'alice');
    await owner.refreshGallery(scope);
    await owner.loadMoreGallery(scope);
    expect(owner.entries(scope).map((p) => p.entryId), ['update', 'pin']);
    expect(owner.gallery(scope).loaded, isTrue);
    expect(owner.gallery(scope).error, isNull);
  });

  for (final code in [400, 401, 403, 404]) {
    test('gallery does not retry HTTP $code', () async {
      var calls = 0;
      final owner = library(
        fetch: (_, _) {
          calls++;
          throw ApiException(code, 'rejected');
        },
      );
      addTearDown(owner.dispose);
      await owner.refreshGallery(const PhotoScope(userId: 'alice'));
      expect(calls, 1);
    });
  }

  test('an explicit retry recovers a rejected gallery', () async {
    var fail = true;
    final owner = library(
      fetch: (_, _) async {
        if (fail) throw ApiException(400, 'failed');
        return GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('pin'))]);
      },
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(userId: 'alice');
    await owner.refreshGallery(scope);
    expect(owner.gallery(scope).error, isNotNull);
    fail = false;
    await owner.refreshGallery(scope);
    expect(owner.gallery(scope).error, isNull);
    expect(owner.gallery(scope).photos.single.id, 'pin');
  });

  test('completed pages survive restart when a later page fails', () async {
    final owner = library(
      fetch: (_, cursor) async {
        if (cursor != null) throw ApiException(503, 'offline');
        return GalleryPhotoPage(
          items: [GalleryPhotoRecord(pin, photo('pin'))],
          nextCursor: 'next',
        );
      },
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(userId: 'alice');
    await owner.refreshGallery(scope);
    expect(await owner.loadMoreGallery(scope), isFalse);
    expect(owner.gallery(scope).error, isNull);
    expect(owner.gallery(scope).photos.single.id, 'pin');
    final restored = library(
      fetch: (_, _) async => throw ApiException(503, 'offline'),
    );
    addTearDown(restored.dispose);
    await restored.hydrate();
    expect(restored.entries(scope).single.pinId, 'pin');
  });

  for (final failure in <Exception>[
    http.ClientException('connection closed'),
    TimeoutException('request timed out'),
    ApiException.withInner(
      400,
      'socket failed',
      http.ClientException('offline'),
      StackTrace.current,
    ),
  ]) {
    test('gallery retries transport failure ${failure.runtimeType}', () async {
      var calls = 0;
      final owner = library(
        fetch: (_, _) async {
          if (++calls == 1) throw failure;
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
          );
        },
      );
      addTearDown(owner.dispose);
      const scope = PhotoScope(userId: 'alice');
      await owner.refreshGallery(scope);
      expect(owner.gallery(scope).photos.single.id, 'pin');
      expect(owner.gallery(scope).error, isNull);
      expect(calls, 2);
    });
  }

  group('paged gallery', () {
    const scope = PhotoScope(groupId: 'group');
    // Newest first: photo 0 is the most recent.
    PinPhotoDto dated(int index) => PinPhotoDto(
      id: 'p$index',
      pinId: 'p$index',
      contributorId: 'alice',
      contributorUsername: 'Alice',
      observedAt: DateTime.utc(2026).subtract(Duration(days: index)),
      isOriginal: true,
    );
    PinEntity place(int index, {String group = 'group'}) => PinEntity(
      pinId: 'p$index',
      latitude: 0,
      longitude: 0,
      creator: 'alice',
      groupId: group,
      creationDate: DateTime.utc(2026).subtract(Duration(days: index)),
      ttl: DateTime.utc(2027),
      lastSynced: DateTime.utc(2026),
      onlySession: false,
    );
    late List<int> server;
    late List<String?> requested;
    late Set<String?> failing;
    setUp(() {
      server = [for (var i = 0; i < 50; i++) i];
      requested = [];
      failing = {};
    });
    Future<GalleryPhotoPage> serve(PhotoScope _, String? cursor) async {
      requested.add(cursor);
      if (failing.contains(cursor)) throw ApiException(429, 'busy');
      final rest = server
          .where((i) => cursor == null || i > int.parse(cursor))
          .toList();
      final page = rest.take(10).toList();
      return GalleryPhotoPage(
        items: [for (final i in page) GalleryPhotoRecord(place(i), dated(i))],
        nextCursor: rest.length > 10 ? '${page.last}' : null,
        pinCount: cursor == null ? server.length : null,
      );
    }

    List<String> ids(PhotoLibrary owner) =>
        owner.gallery(scope).photos.map((p) => p.id).toList();
    List<String> range(int start, int end) => [
      for (var i = start; i < end; i++) 'p$i',
    ];

    test('requests one page until more is asked for', () async {
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.refreshGallery(scope);
      expect(requested, [null]);
      expect(ids(owner), range(0, 10));
      expect(owner.gallery(scope).hasMore, isTrue);
      expect(owner.gallery(scope).pinCount, 50);

      final both = await Future.wait([
        owner.loadMoreGallery(scope),
        owner.loadMoreGallery(scope),
      ]);
      expect(both, [true, true]);
      expect(requested, [null, '9']);
      expect(ids(owner), range(0, 20));

      await owner.loadEntireGallery(scope);
      expect(ids(owner), range(0, 50));
      expect(owner.gallery(scope).hasMore, isFalse);
      expect(await owner.loadMoreGallery(scope), isFalse);
      expect(requested, hasLength(5));
    });

    test('cached photos never leave gaps after the loaded pages', () async {
      await pins.putMultiple([place(3), place(30)]);
      await histories.putMultiple({
        'p3': [dated(3)],
        'p30': [dated(30)],
      });
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.hydrate();
      expect(ids(owner), ['p3', 'p30']);
      await owner.refreshGallery(scope);
      expect(ids(owner), range(0, 10));
    });

    test('a refresh keeps scrolled pages and drops deleted photos', () async {
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.refreshGallery(scope);
      await owner.loadMoreGallery(scope);
      server
        ..remove(4)
        ..insert(0, -1);
      await owner.refreshGallery(scope);
      expect(ids(owner), ['p-1', ...range(0, 4), ...range(5, 20)]);
      await owner.loadMoreGallery(scope);
      expect(requested.last, '19');
      expect(ids(owner), hasLength(30));
    });

    test('a refresh restarts when newer pages do not connect', () async {
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.refreshGallery(scope);
      server = [for (var i = -30; i < 50; i++) i];
      await owner.refreshGallery(scope);
      expect(ids(owner), range(-30, -20));
      await owner.loadEntireGallery(scope);
      expect(ids(owner), range(-30, 50));
    });

    test('photos deleted on a later page are removed there', () async {
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.loadEntireGallery(scope);
      final restored = library(fetch: serve);
      addTearDown(restored.dispose);
      server
        ..remove(15)
        ..remove(49);
      await restored.loadEntireGallery(scope);
      expect(ids(restored), [...range(0, 15), ...range(16, 49)]);
      expect(restored.history('p15'), isEmpty);
    });

    test('a failed page keeps the grid and resumes by itself', () async {
      final owner = library(
        fetch: serve,
        retryDelays: const [Duration(milliseconds: 20)],
      );
      addTearDown(owner.dispose);
      final subscription = owner.watchGallery(scope).listen((_) {});
      addTearDown(subscription.cancel);
      await owner.refreshGallery(scope);
      failing = {'9'};
      expect(await owner.loadMoreGallery(scope), isFalse);
      expect(owner.gallery(scope).error, isNull);
      expect(ids(owner), range(0, 10));
      // Scrolling does not hammer the server while a retry is pending.
      final before = requested.length;
      expect(await owner.loadMoreGallery(scope), isFalse);
      expect(requested, hasLength(before));
      failing = {};
      await pumpUntil(() => ids(owner).length == 20);
      expect(ids(owner), range(0, 20));
    });

    test('leaving a public group restores photos on every page', () async {
      const user = PhotoScope(userId: 'alice');
      // Photos of another group keep the newest page connected.
      PinEntity mixed(int i) => place(i, group: i.isEven ? 'group' : 'other');
      final owner = library(
        fetch: (scope, cursor) async {
          final page = await serve(scope, cursor);
          return GalleryPhotoPage(
            items: [
              for (final record in page.items)
                GalleryPhotoRecord(
                  mixed(int.parse(record.photo.id.substring(1))),
                  record.photo,
                ),
            ],
            nextCursor: page.nextCursor,
            pinCount: page.pinCount,
          );
        },
      );
      addTearDown(owner.dispose);
      final subscription = owner.watchGallery(user).listen((_) {});
      addTearDown(subscription.cancel);
      await owner.refreshGallery(user);
      await owner.loadMoreGallery(user);
      await owner.removeGroup('group');
      await owner.reloadAfterLeaving('group');
      await owner.loadMoreGallery(user);
      expect(owner.gallery(user).photos.map((p) => p.id), range(0, 20));
      expect(owner.gallery(user).pinCount, 50);
    });

    test('the pin count follows uploads and deletions', () async {
      final owner = library(fetch: serve);
      addTearDown(owner.dispose);
      await owner.refreshGallery(scope);
      await owner.accept(place(-1), dated(-1));
      expect(owner.gallery(scope).pinCount, 51);
      expect(ids(owner).first, 'p-1');
      await owner.removePins(['p-1', 'p2']);
      expect(owner.gallery(scope).pinCount, 49);
    });
  });

  group('background gallery refresh failures', () {
    const scope = PhotoScope(userId: 'alice');
    const retry = [Duration(milliseconds: 20)];

    test(
      'a loaded gallery stays clean on resume failure and recovers',
      () async {
        var offline = false;
        var calls = 0;
        var items = [photo('pin')];
        final owner = library(
          retryDelays: retry,
          fetch: (_, _) async {
            calls++;
            if (offline) throw http.ClientException('network not ready');
            return GalleryPhotoPage(
              items: items.map((p) => GalleryPhotoRecord(pin, p)).toList(),
            );
          },
        );
        addTearDown(owner.dispose);
        final snapshots = <PhotoGallerySnapshot>[];
        final subscription = owner.watchGallery(scope).listen(snapshots.add);
        addTearDown(subscription.cancel);
        await owner.refreshGallery(scope);
        expect(owner.gallery(scope).loaded, isTrue);

        // App resume while the connection is still coming up.
        offline = true;
        final before = calls;
        await owner.refreshActive();
        expect(calls, greaterThan(before));
        expect(owner.gallery(scope).error, isNull);
        expect(owner.gallery(scope).photos.single.id, 'pin');

        // The connection returns; the retained gallery retries by itself.
        offline = false;
        items = [photo('pin'), photo('update')];
        await pumpUntil(() => owner.gallery(scope).photos.length == 2);
        expect(owner.gallery(scope).error, isNull);
        expect(snapshots.where((s) => s.error != null), isEmpty);
      },
    );

    test('an initial transient failure is shown and then retried', () async {
      var offline = true;
      final owner = library(
        retryDelays: retry,
        fetch: (_, _) async {
          if (offline) throw ApiException(503, 'unavailable');
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
          );
        },
      );
      addTearDown(owner.dispose);
      final snapshots = <PhotoGallerySnapshot>[];
      final subscription = owner.watchGallery(scope).listen(snapshots.add);
      addTearDown(subscription.cancel);
      await pumpUntil(() => owner.gallery(scope).error != null);
      offline = false;
      await pumpUntil(() => owner.gallery(scope).loaded);
      expect(owner.gallery(scope).error, isNull);
      expect(owner.gallery(scope).photos.single.id, 'pin');
    });

    test('a rejected refresh stays visible and is not retried', () async {
      var reject = false;
      var calls = 0;
      final owner = library(
        retryDelays: retry,
        fetch: (_, _) async {
          calls++;
          if (reject) throw ApiException(400, 'bad request');
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
          );
        },
      );
      addTearDown(owner.dispose);
      final subscription = owner.watchGallery(scope).listen((_) {});
      addTearDown(subscription.cancel);
      await owner.refreshGallery(scope);
      reject = true;
      await owner.refreshGallery(scope);
      final after = calls;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(owner.gallery(scope).error, isA<ApiException>());
      expect(calls, after);
    });

    test('leaving the gallery cancels pending retries', () async {
      var calls = 0;
      final owner = library(
        retryDelays: retry,
        fetch: (_, _) async {
          calls++;
          throw http.ClientException('offline');
        },
      );
      addTearDown(owner.dispose);
      final subscription = owner.watchGallery(scope).listen((_) {});
      await pumpUntil(() => owner.gallery(scope).error != null);
      await subscription.cancel();
      final after = calls;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(calls, after);
    });
  });

  test('reading all pin histories scans the photo library only once', () async {
    const count = 200;
    final owner = library(
      fetch: (_, _) async => GalleryPhotoPage(
        items: [
          for (var i = 0; i < count; i++)
            GalleryPhotoRecord(
              PinEntity(
                pinId: 'photo-$i',
                latitude: 0,
                longitude: 0,
                creator: 'alice',
                groupId: 'group',
                creationDate: DateTime.utc(2026),
                ttl: DateTime.utc(2026),
                onlySession: false,
              ),
              _CountedPhoto('photo-$i'),
            ),
        ],
      ),
    );
    addTearDown(owner.dispose);
    await owner.refreshGallery(const PhotoScope(userId: 'alice'));
    _CountedPhoto.parentReads = 0;
    for (var i = 0; i < count; i++) {
      expect(owner.history('photo-$i').single.id, 'photo-$i');
    }
    expect(_CountedPhoto.parentReads, lessThanOrEqualTo(count * 2));
  });

  test(
    'publishes the first gallery page while the next page is pending',
    () async {
      final nextPage = Completer<GalleryPhotoPage>();
      final secondPageStarted = Completer<void>();
      final firstPagePublished = Completer<PhotoGallerySnapshot>();
      final owner = library(
        fetch: (_, cursor) async {
          if (cursor == null) {
            return GalleryPhotoPage(
              items: [GalleryPhotoRecord(pin, photo('pin'))],
              nextCursor: 'next',
            );
          }
          secondPageStarted.complete();
          return nextPage.future;
        },
      );
      addTearDown(owner.dispose);
      const scope = PhotoScope(userId: 'alice');
      final subscription = owner.watchGallery(scope).listen((snapshot) {
        if (snapshot.photos.isNotEmpty && !firstPagePublished.isCompleted) {
          firstPagePublished.complete(snapshot);
        }
      });
      addTearDown(subscription.cancel);
      await owner.refreshGallery(scope);
      expect(secondPageStarted.isCompleted, isFalse);
      final more = owner.loadMoreGallery(scope);
      await secondPageStarted.future;
      final snapshot = await firstPagePublished.future.timeout(
        const Duration(seconds: 5),
      );
      expect(snapshot.photos.map((p) => p.id), ['pin']);
      nextPage.complete(const GalleryPhotoPage(items: []));
      expect(await more, isTrue);
    },
  );

  test('recovers a gallery when a later page temporarily fails', () async {
    var attempts = 0;
    final owner = library(
      fetch: (_, cursor) async {
        if (cursor == null) {
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
            nextCursor: 'next',
          );
        }
        if (attempts++ == 0) throw ApiException(503, 'temporary');
        return GalleryPhotoPage(
          items: [GalleryPhotoRecord(pin, photo('update'))],
        );
      },
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(groupId: 'group');
    await owner.refreshGallery(scope);
    await owner.loadMoreGallery(scope);
    expect(
      owner.gallery(scope).photos.map((photo) => photo.id),
      containsAll(['pin', 'update']),
    );
    expect(owner.gallery(scope).error, isNull);
    expect(owner.gallery(scope).loaded, isTrue);
  });

  test('group last-good updates survive failure, retry, and authoritative deletion', () async {
    var fail = false;
    var items = [photo('pin'), photo('update')];
    final owner = library(
      fetch: (_, _) async {
        if (fail) throw ApiException(503, 'offline');
        return GalleryPhotoPage(
          items: items.map((p) => GalleryPhotoRecord(pin, p)).toList(),
        );
      },
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(groupId: 'group');
    await owner.refreshGallery(scope);
    expect(owner.gallery(scope).photos.map((p) => p.id), ['update', 'pin']);
    fail = true;
    await owner.refreshGallery(scope);
    expect(owner.gallery(scope).photos.length, 2);
    // A transient failure keeps the last-good gallery without flagging it.
    expect(owner.gallery(scope).error, isNull);
    fail = false;
    items = [photo('pin')];
    await owner.refreshGallery(scope);
    expect(owner.gallery(scope).photos.single.id, 'pin');
    expect(owner.gallery(scope).error, isNull);
  });

  test(
    'successful gallery recovery clears a stale detail history error',
    () async {
      final owner = library(
        fetch: (_, _) async =>
            GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('update'))]),
        history: (_) async => throw ApiException(503, 'offline'),
      );
      addTearDown(owner.dispose);
      final events = <List<PinPhotoDto>>[];
      final errors = <Object>[];
      final subscription = owner
          .watchHistory('pin')
          .listen(events.add, onError: (Object error) => errors.add(error));
      addTearDown(subscription.cancel);

      await expectLater(
        owner.refreshHistory('pin'),
        throwsA(isA<ApiException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors, isNotEmpty);
      final previousErrors = errors.length;

      await owner.refreshGallery(const PhotoScope(groupId: 'group'));
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(previousErrors));
      expect(events.last.map((item) => item.id), ['update']);
    },
  );

  test(
    'group access purge clears photo state, persisted history, and signed URLs',
    () async {
      final otherPin = PinEntity(
        pinId: 'other-pin',
        latitude: 0,
        longitude: 0,
        creator: 'alice',
        groupId: 'other-group',
        creationDate: DateTime.utc(2026),
        ttl: DateTime.utc(2027),
        lastSynced: DateTime.utc(2026),
        onlySession: false,
      );
      final otherPhoto = photo('other-pin', pinId: 'other-pin');
      final revoked = <String>{};
      var offline = false;
      final owner = library(
        fetch: (scope, _) async {
          if (offline) throw ApiException(503, 'offline');
          final records = [
            GalleryPhotoRecord(pin, photo('update')),
            GalleryPhotoRecord(otherPin, otherPhoto),
          ];
          return GalleryPhotoPage(
            items: records
                .where((record) => scope.contains(record.pin, record.photo))
                .toList(),
          );
        },
        history: (_) async {
          if (offline) throw ApiException(503, 'offline');
          return [photo('update')];
        },
        revokePinUrls: revoked.addAll,
      );
      addTearDown(owner.dispose);
      const groupScope = PhotoScope(groupId: 'group');
      const userScope = PhotoScope(userId: 'alice');
      await owner.refreshGallery(groupScope);
      await owner.refreshGallery(userScope);

      await owner.removeGroup('group');

      expect(owner.gallery(groupScope).photos, isEmpty);
      expect(owner.gallery(userScope).photos.map((item) => item.id), [
        'other-pin',
      ]);
      expect(owner.history('pin'), isEmpty);
      expect(revoked, contains('pin'));
      expect((await histories.get('pin'))?.photos, isEmpty);

      offline = true;
      await owner.refreshGallery(groupScope);
      await expectLater(
        owner.refreshHistory('pin'),
        throwsA(isA<ApiException>()),
      );
      expect(owner.gallery(groupScope).photos, isEmpty);
      expect(owner.history('pin'), isEmpty);
      expect((await histories.get('pin'))?.photos, isEmpty);
    },
  );

  test(
    'resume retries failed sync gallery scopes without an active gallery view',
    () async {
      var calls = 0;
      final owner = library(
        fetch: (_, _) async {
          if (++calls <= 2) throw ApiException(503, 'offline');
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('update'))],
          );
        },
      );
      addTearDown(owner.dispose);
      const scope = PhotoScope(groupId: 'group');
      await owner.refreshGallery(scope);
      expect(owner.gallery(scope).photos, isEmpty);

      await owner.refreshActive();

      expect(calls, 3);
      expect(owner.gallery(scope).photos.single.id, 'update');
      expect(owner.gallery(scope).error, isNull);
      await owner.refreshActive();
      expect(
        calls,
        3,
        reason: 'successful unwatched scopes no longer need retry',
      );
    },
  );

  test(
    'group purge fences late gallery records for previously unknown pins',
    () async {
      final page = Completer<GalleryPhotoPage>();
      final owner = library(fetch: (_, _) => page.future);
      addTearDown(owner.dispose);
      final refresh = owner.refreshGallery(const PhotoScope(userId: 'alice'));
      await owner.removeGroup('group');
      page.complete(
        GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('update'))]),
      );
      await refresh;
      expect(owner.history('pin'), isEmpty);
      expect(owner.gallery(const PhotoScope(userId: 'alice')).photos, isEmpty);
      expect((await histories.get('pin'))?.photos ?? [], isEmpty);
    },
  );

  for (final userScoped in [true, false]) {
    test('leaving a public group reloads its pins in the open '
        '${userScoped ? 'user' : 'group'} gallery', () async {
      final scope = userScoped
          ? const PhotoScope(userId: 'alice')
          : const PhotoScope(groupId: 'group');
      final owner = library(
        fetch: (_, _) async =>
            GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('update'))]),
      );
      addTearDown(owner.dispose);
      final subscription = owner.watchGallery(scope).listen((_) {});
      addTearDown(subscription.cancel);
      await owner.refreshGallery(scope);
      expect(owner.gallery(scope).photos, hasLength(1));

      await owner.removeGroup('group');
      expect(owner.gallery(scope).photos, isEmpty);
      await owner.reloadAfterLeaving('group');

      expect(owner.gallery(scope).photos.single.id, 'update');
      expect(await pins.get('pin'), isNotNull);
    });
  }

  test('leaving during a gallery refresh reloads the fenced page', () async {
    final stale = Completer<GalleryPhotoPage>();
    var calls = 0;
    final page = GalleryPhotoPage(
      items: [GalleryPhotoRecord(pin, photo('update'))],
    );
    final owner = library(
      fetch: (_, _) => ++calls == 1 ? stale.future : Future.value(page),
    );
    addTearDown(owner.dispose);
    const scope = PhotoScope(userId: 'alice');
    final subscription = owner.watchGallery(scope).listen((_) {});
    addTearDown(subscription.cancel);
    await owner.removeGroup('group');
    final reload = owner.reloadAfterLeaving('group');
    stale.complete(page);
    await reload;
    expect(calls, 2);
    expect(owner.gallery(scope).photos.single.id, 'update');
  });

  test('leaving a private group keeps its photos purged', () async {
    var member = true;
    final owner = library(
      fetch: (scope, _) async {
        if (member) {
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('update'))],
          );
        }
        if (scope.groupId != null) throw ApiException(403, 'denied');
        return const GalleryPhotoPage(items: []);
      },
    );
    addTearDown(owner.dispose);
    const scopes = [PhotoScope(userId: 'alice'), PhotoScope(groupId: 'group')];
    for (final scope in scopes) {
      final subscription = owner.watchGallery(scope).listen((_) {});
      addTearDown(subscription.cancel);
      await owner.refreshGallery(scope);
    }
    member = false;
    await owner.removeGroup('group');
    await owner.reloadAfterLeaving('group');
    for (final scope in scopes) {
      expect(owner.gallery(scope).photos, isEmpty);
    }
    expect(await pins.get('pin'), isNull);
  });

  for (final status in [503, 403, 404]) {
    test(
      'late history $status cannot replace newer gallery recovery',
      () async {
        final pending = Completer<List<PinPhotoDto>>();
        final owner = library(
          fetch: (_, _) async => GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('update'))],
          ),
          history: (_) => pending.future,
        );
        addTearDown(owner.dispose);
        final refresh = owner.refreshHistory('pin');
        await owner.refreshGallery(const PhotoScope(groupId: 'group'));
        pending.completeError(ApiException(status, 'stale history failure'));
        expect((await refresh).map((photo) => photo.id), ['update']);
        expect(owner.history('pin').single.id, 'update');
        expect((await histories.get('pin'))?.photos.single.id, 'update');
      },
    );
  }

  test('a delayed accepted upload cannot restore a removed group', () async {
    final owner = library(
      fetch: (_, _) async => const GalleryPhotoPage(items: []),
    );
    addTearDown(owner.dispose);
    await owner.accept(pin, photo('pin'));
    await owner.removeGroup('group');
    await owner.accept(pin, photo('update'));
    expect(owner.history('pin'), isEmpty);
    expect((await histories.get('pin'))?.photos, isEmpty);
  });

  test('a fresh authorized write after rejoining can publish again', () async {
    final owner = library(
      fetch: (_, _) async => const GalleryPhotoPage(items: []),
    );
    addTearDown(owner.dispose);
    await owner.accept(pin, photo('pin'));
    final staleWrite = owner.beginWrite();
    await owner.removeGroup('group');
    expect(
      await owner.accept(pin, photo('late'), startedAt: staleWrite),
      isFalse,
    );
    final freshWrite = owner.beginWrite();
    expect(
      await owner.accept(pin, photo('fresh'), startedAt: freshWrite),
      isTrue,
    );
    expect(owner.history('pin').single.id, 'fresh');
  });
  test(
    'accepted upload survives an older in-flight gallery snapshot',
    () async {
      final pending = Completer<GalleryPhotoPage>();
      final owner = library(fetch: (_, _) => pending.future);
      addTearDown(owner.dispose);
      const scope = PhotoScope(userId: 'alice');
      final refresh = owner.refreshGallery(scope);
      await owner.accept(pin, photo('update'));
      pending.complete(
        GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('pin'))]),
      );
      await refresh;
      expect(owner.gallery(scope).photos.map((p) => p.id), contains('update'));
      expect(
        (await histories.get('pin'))!.photos.map((p) => p.id),
        contains('update'),
      );
    },
  );
  test(
    'detail deduplicates and session disposal fences late persistence',
    () async {
      final pending = Completer<List<PinPhotoDto>>();
      var calls = 0;
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
        history: (_) {
          calls++;
          return pending.future;
        },
      );
      final first = owner.refreshHistory('pin');
      final second = owner.refreshHistory('pin');
      owner.dispose();
      pending.complete([photo('update')]);
      await Future.wait([first, second]);
      expect(calls, 1);
      expect(await histories.get('pin'), isNull);
    },
  );
  test(
    'authoritative access loss clears cached scope and persistent photos',
    () async {
      var deny = false;
      final owner = library(
        fetch: (_, _) async {
          if (deny) throw ApiException(403, 'forbidden');
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('update'))],
          );
        },
      );
      addTearDown(owner.dispose);
      const scope = PhotoScope(groupId: 'group');
      await owner.refreshGallery(scope);
      deny = true;
      await owner.refreshGallery(scope);
      expect(owner.gallery(scope).photos, isEmpty);
      expect((await histories.get('pin'))?.photos ?? [], isEmpty);
    },
  );
  test(
    'history transient failure keeps last good and explicit retry recovers',
    () async {
      var fail = false;
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
        history: (_) async {
          if (fail) throw ApiException(503, 'offline');
          return [photo('pin'), photo('update')];
        },
      );
      addTearDown(owner.dispose);
      await owner.refreshHistory('pin');
      fail = true;
      await expectLater(
        owner.refreshHistory('pin'),
        throwsA(isA<ApiException>()),
      );
      expect(owner.history('pin').length, 2);
      fail = false;
      await owner.refreshHistory('pin');
      expect(owner.history('pin').length, 2);
    },
  );
  test(
    'accepted upload recovers an active history stream after a fetch error',
    () async {
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
        history: (_) async => throw ApiException(503, 'offline'),
      );
      addTearDown(owner.dispose);
      final events = <List<PinPhotoDto>>[];
      final errors = <Object>[];
      final subscription = owner
          .watchHistory('pin')
          .listen(events.add, onError: (Object error) => errors.add(error));
      addTearDown(subscription.cancel);
      await expectLater(
        owner.refreshHistory('pin'),
        throwsA(isA<ApiException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors, isNotEmpty);
      final errorsBeforeAccept = errors.length;

      await owner.accept(pin, photo('update'));
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(errorsBeforeAccept));
      expect(events.last.map((item) => item.id), contains('update'));
    },
  );
  test(
    'concurrent detail and renewal share the pending history read',
    () async {
      final pending = Completer<List<PinPhotoDto>>();
      var resolutions = 0;
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
        history: (_) => pending.future,
        resolve: (ids) async {
          resolutions++;
          return {for (final id in ids) id: photo(id)};
        },
      );
      addTearDown(owner.dispose);
      await owner.accept(pin, photo('update'));
      final detail = owner.refreshHistory('pin');
      final image = owner.renew('update');
      pending.complete([photo('pin'), photo('update')]);
      await detail;
      expect((await image)?.id, 'update');
      expect(resolutions, 0);
    },
  );
  test('batched renewal keeps incomplete per-item failures and publishes successful peers', () async {
    final owner = library(
      fetch: (_, _) async => const GalleryPhotoPage(items: []),
      resolve: (_) async => {'pin': photo('pin')},
    );
    addTearDown(owner.dispose);
    await owner.accept(pin, photo('update'));
    final failure = expectLater(owner.renew('update'), throwsStateError);
    final success = owner.renew('pin');
    expect((await success)?.id, 'pin');
    await failure;
    expect(
      owner.history('pin').map((p) => p.id),
      containsAll(['pin', 'update']),
    );
  });
  test(
    'confirmed deletion fences older gallery and history responses',
    () async {
      final gallery = Completer<GalleryPhotoPage>();
      final detail = Completer<List<PinPhotoDto>>();
      final owner = library(
        fetch: (_, _) => gallery.future,
        history: (_) => detail.future,
      );
      addTearDown(owner.dispose);
      await owner.accept(pin, photo('update'));
      final refreshing = owner.refreshGallery(
        const PhotoScope(groupId: 'group'),
      );
      final history = owner.refreshHistory('pin');
      await owner.removePins(['pin']);
      gallery.complete(
        GalleryPhotoPage(items: [GalleryPhotoRecord(pin, photo('update'))]),
      );
      detail.complete([photo('update')]);
      await Future.wait([refreshing, history]);
      expect(owner.history('pin'), isEmpty);
      expect((await histories.get('pin'))?.photos, isEmpty);
    },
  );
  test(
    'late history failure after deletion does not restore an error state',
    () async {
      final pending = Completer<List<PinPhotoDto>>();
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
        history: (_) => pending.future,
      );
      addTearDown(owner.dispose);
      await owner.accept(pin, photo('update'));
      final refresh = owner.refreshHistory('pin');
      await owner.removePins(['pin']);
      pending.completeError(ApiException(503, 'late offline'));

      expect(await refresh, isEmpty);
      expect(owner.history('pin'), isEmpty);
      expect((await histories.get('pin'))?.photos, isEmpty);
    },
  );
  test('last-good metadata persists across repository restart', () async {
    final first = library(
      fetch: (_, _) async => GalleryPhotoPage(
        items: [
          GalleryPhotoRecord(pin, photo('pin')),
          GalleryPhotoRecord(pin, photo('update')),
        ],
      ),
    );
    await first.refreshGallery(const PhotoScope(groupId: 'group'));
    first.dispose();
    final second = library(
      fetch: (_, _) async => throw ApiException(503, 'offline'),
    );
    addTearDown(second.dispose);
    await second.hydrate();
    expect(
      second
          .gallery(const PhotoScope(groupId: 'group'))
          .photos
          .map((p) => p.id),
      ['update', 'pin'],
    );
  });

  test(
    'remote gallery refresh keeps unsynced drafts until accepted replacement',
    () async {
      final draft = PinEntity(
        pinId: 'draft',
        latitude: 0,
        longitude: 0,
        creator: 'alice',
        groupId: 'group',
        creationDate: DateTime.utc(2026),
        ttl: DateTime.utc(2027),
        onlySession: false,
      );
      final draftPhoto = PinPhotoDto(
        id: 'draft',
        pinId: 'draft',
        contributorId: 'alice',
        contributorUsername: '',
        observedAt: draft.creationDate,
        isOriginal: true,
      );
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
      );
      addTearDown(owner.dispose);
      await owner.accept(draft, draftPhoto);
      await owner.refreshGallery(const PhotoScope(userId: 'alice'));
      expect(
        owner.gallery(const PhotoScope(userId: 'alice')).photos.single.id,
        'draft',
      );
    },
  );

  test(
    'sync original ingestion preserves existing update records and URLs',
    () async {
      final owner = library(
        fetch: (_, _) async => const GalleryPhotoPage(items: []),
      );
      addTearDown(owner.dispose);
      await owner.accept(pin, photo('update'));
      await owner.ingestOriginals([
        PinWithOptionalImageDto(
          id: 'pin',
          latitude: 0,
          longitude: 0,
          creationDate: DateTime.utc(2026),
          creationUser: 'alice',
          groupId: 'group',
          image: 'https://images.test/original',
        ),
      ]);
      expect(
        owner.history('pin').map((p) => p.id),
        containsAll(['pin', 'update']),
      );
      expect(owner.history('pin').first.image, 'https://images.test/original');
    },
  );

  test(
    'photo changes only notify galleries and history for the affected pin',
    () async {
      final otherPin = PinEntity(
        pinId: 'other',
        latitude: 0,
        longitude: 0,
        creator: 'alice',
        groupId: 'other-group',
        creationDate: DateTime.utc(2026),
        ttl: DateTime.utc(2027),
        lastSynced: DateTime.utc(2026),
        onlySession: false,
      );
      final owner = library(
        fetch: (scope, _) async => GalleryPhotoPage(
          items: scope.groupId == 'group'
              ? [
                  GalleryPhotoRecord(pin, photo('pin')),
                  GalleryPhotoRecord(pin, photo('update')),
                ]
              : [GalleryPhotoRecord(otherPin, photo('other', pinId: 'other'))],
        ),
        history: (_) async => [photo('pin'), photo('update')],
      );
      addTearDown(owner.dispose);
      const firstScope = PhotoScope(groupId: 'group');
      const otherScope = PhotoScope(groupId: 'other-group');
      var firstGalleryEvents = 0;
      var otherGalleryEvents = 0;
      var firstHistoryEvents = 0;
      final subscriptions = [
        owner.watchGallery(firstScope).listen((_) => firstGalleryEvents++),
        owner.watchGallery(otherScope).listen((_) => otherGalleryEvents++),
        owner.watchHistory('pin').listen((_) => firstHistoryEvents++),
      ];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      await Future.wait([
        owner.refreshGallery(firstScope),
        owner.refreshGallery(otherScope),
        owner.refreshHistory('pin'),
      ]);
      await Future<void>.delayed(Duration.zero);
      final firstGalleryBefore = firstGalleryEvents;
      final firstHistoryBefore = firstHistoryEvents;
      final otherGalleryBefore = otherGalleryEvents;

      await owner.accept(otherPin, photo('other-update', pinId: 'other'));

      expect(firstGalleryEvents, firstGalleryBefore);
      expect(firstHistoryEvents, firstHistoryBefore);
      expect(otherGalleryEvents, greaterThan(otherGalleryBefore));
    },
  );

  test(
    'app resume refreshes only galleries and histories still being watched',
    () async {
      final galleryCalls = <PhotoScope, int>{};
      final historyCalls = <String, int>{};
      final owner = library(
        fetch: (scope, _) async {
          galleryCalls.update(scope, (count) => count + 1, ifAbsent: () => 1);
          return const GalleryPhotoPage(items: []);
        },
        history: (pinId) async {
          historyCalls.update(pinId, (count) => count + 1, ifAbsent: () => 1);
          return const [];
        },
      );
      addTearDown(owner.dispose);
      const activeScope = PhotoScope(groupId: 'active');
      const inactiveScope = PhotoScope(groupId: 'inactive');
      final activeGallery = owner.watchGallery(activeScope).listen((_) {});
      final activeHistory = owner.watchHistory('active-pin').listen((_) {});
      await Future.wait([
        owner.refreshGallery(activeScope),
        owner.refreshHistory('active-pin'),
      ]);

      final inactiveGallery = owner.watchGallery(inactiveScope).listen((_) {});
      final inactiveHistory = owner.watchHistory('inactive-pin').listen((_) {});
      await Future.wait([
        owner.refreshGallery(inactiveScope),
        owner.refreshHistory('inactive-pin'),
      ]);
      await inactiveGallery.cancel();
      await inactiveHistory.cancel();

      final activeGalleryBefore = galleryCalls[activeScope]!;
      final inactiveGalleryBefore = galleryCalls[inactiveScope]!;
      final activeHistoryBefore = historyCalls['active-pin']!;
      final inactiveHistoryBefore = historyCalls['inactive-pin']!;
      await owner.refreshActive();
      expect(galleryCalls[activeScope], activeGalleryBefore + 1);
      expect(galleryCalls[inactiveScope], inactiveGalleryBefore);
      expect(historyCalls['active-pin'], activeHistoryBefore + 1);
      expect(historyCalls['inactive-pin'], inactiveHistoryBefore);

      await activeGallery.cancel();
      await activeHistory.cancel();
      await owner.refreshActive();
      expect(galleryCalls[activeScope], activeGalleryBefore + 1);
      expect(historyCalls['active-pin'], activeHistoryBefore + 1);
    },
  );

  test(
    'watchHistory reuses freshly loaded group gallery without a network fetch',
    () async {
      var historyFetches = 0;
      final owner = library(
        fetch: (_, _) async => GalleryPhotoPage(
          items: [
            GalleryPhotoRecord(pin, photo('pin')),
            GalleryPhotoRecord(pin, photo('update')),
          ],
        ),
        history: (_) async {
          historyFetches++;
          return [photo('pin'), photo('update')];
        },
      );
      addTearDown(owner.dispose);

      await owner.refreshGallery(const PhotoScope(groupId: 'group'));
      final events = <List<PinPhotoDto>>[];
      final sub = owner.watchHistory('pin').listen(events.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(historyFetches, 0);
      expect(events, isNotEmpty);
      expect(events.last.map((p) => p.id), ['pin', 'update']);
    },
  );

  test(
    'refreshGallery publishes each page once without duplicate post-loop write',
    () async {
      var publishCount = 0;
      final owner = library(
        fetch: (_, _) async => GalleryPhotoPage(
          items: [GalleryPhotoRecord(pin, photo('pin'))],
        ),
        publish: (_, _) => publishCount++,
      );
      addTearDown(owner.dispose);

      await owner.refreshGallery(const PhotoScope(groupId: 'group'));
      expect(publishCount, 1);
    },
  );

  test(
    'watchGallery reuses fresh gallery on resubscribe until invalidated or explicitly refreshed',
    () async {
      var pageFetches = 0;
      const scope = PhotoScope(userId: 'alice');
      final owner = library(
        fetch: (_, _) async {
          pageFetches++;
          return GalleryPhotoPage(
            items: [GalleryPhotoRecord(pin, photo('pin'))],
          );
        },
      );
      addTearDown(owner.dispose);

      final firstSub = owner.watchGallery(scope).listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(pageFetches, 1);
      await firstSub.cancel();

      // Re-subscribing immediately (e.g. switching back to Profile tab) reuses
      // the in-memory gallery without re-fetching or rewriting Drift rows.
      final snapshots = <PhotoGallerySnapshot>[];
      final secondSub = owner.watchGallery(scope).listen(snapshots.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(pageFetches, 1);
      expect(snapshots, isNotEmpty);
      expect(snapshots.last.loaded, isTrue);
      expect(snapshots.last.photos.map((p) => p.id), ['pin']);
      await secondSub.cancel();

      // Explicit refresh always fetches.
      await owner.refreshGallery(scope);
      expect(pageFetches, 2);

      // Joining/restoring a group invalidates user-scoped freshness.
      owner.restoreGroupAccess('group-2', startedAt: owner.beginWrite());
      final thirdSub = owner.watchGallery(scope).listen((_) {});
      addTearDown(thirdSub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(pageFetches, 3);
    },
  );

  test(
    'hydrate keeps cached history offline without publishing stale presigned URLs',
    () async {
      await pins.put(pin);
      await histories.putMultiple({
        'pin': [photo('pin')],
      });
      final published = <String>[];
      final staleNow = DateTime.now().toUtc().add(const Duration(hours: 2));
      final owner = PhotoLibrary(
        histories: histories,
        pins: pins,
        fetchPage: (_, _) async => const GalleryPhotoPage(items: []),
        fetchHistory: (_) async => const [],
        resolvePhotos: (_) async => const {},
        publish: (id, _) => published.add(id),
        clock: () => staleNow,
      );
      addTearDown(owner.dispose);

      await owner.hydrate();
      expect(owner.history('pin').map((p) => p.id), ['pin']);
      expect(published, isEmpty);
    },
  );

  test(
    'renew publishes only freshly resolved photos through publishRenewed',
    () async {
      final standardPublishes = <String>[];
      final renewedPublishes = <(String, List<String>)>[];
      final owner = PhotoLibrary(
        histories: histories,
        pins: pins,
        fetchPage: (_, _) async => const GalleryPhotoPage(items: []),
        fetchHistory: (_) async => const [],
        resolvePhotos: (ids) async => {
          for (final id in ids)
            id: PinPhotoDto(
              id: id,
              pinId: 'pin',
              contributorId: 'alice',
              contributorUsername: 'Alice',
              observedAt: DateTime.utc(2026),
              isOriginal: true,
              image: 'https://images.test/$id?signature=fresh',
              imageThumbnail: 'https://images.test/$id-thumb?signature=fresh',
            ),
        },
        publish: (id, _) => standardPublishes.add(id),
        publishRenewed: (id, photos) =>
            renewedPublishes.add((id, photos.map((p) => p.id).toList())),
      );
      addTearDown(owner.dispose);

      await owner.accept(pin, photo('pin'));
      await owner.accept(pin, photo('update'));
      standardPublishes.clear();

      final renewed = await owner.renew('pin');
      expect(renewed?.image, 'https://images.test/pin?signature=fresh');
      expect(standardPublishes, isEmpty);
      expect(renewedPublishes, hasLength(1));
      expect(renewedPublishes.single.$1, 'pin');
      expect(renewedPublishes.single.$2, ['pin']);
    },
  );
}

class _CountedPhoto extends PinPhotoDto {
  _CountedPhoto(String id)
    : super(
        id: id,
        pinId: id,
        contributorId: 'alice',
        contributorUsername: 'Alice',
        observedAt: DateTime.utc(2026),
        isOriginal: true,
      );
  static int parentReads = 0;
  @override
  String get pinId {
    parentReads++;
    return super.pinId;
  }
}

class _UnreadablePins extends PinRepository {
  _UnreadablePins(super.db);
  @override
  Future<List<PinEntity>> getAll() async =>
      throw StateError('cache unavailable');
}

class _UnwritablePins extends PinRepository {
  _UnwritablePins(super.db);
  @override
  Future<void> putMultiple(Iterable<PinEntity> items) async =>
      throw StateError('cache unavailable');
}

Future<void> pumpUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition was not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
