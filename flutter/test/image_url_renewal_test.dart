import 'dart:async';

import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';

import 'support/image_url_server.dart';

const _thumbnailRenewal = 2;
const _fullRenewal = 3;

RemoteImageReference _update(String id, {String pinId = 'pin'}) =>
    RemoteImageReference(kind: RemoteImageKind.pin, id: pinId, photoId: id);

const _original = RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin');

void main() {
  late ImageUrlServer server;
  late ProviderContainer container;
  late RemoteImageSources sources;

  setUp(() {
    server = ImageUrlServer();
    container = imageUrlContainer(server);
    sources = container.read(remoteImageSourcesProvider);
  });

  Future<String?> url(RemoteImageReference image, int attempt) async =>
      (await sources.resolve(image, attempt: attempt))?.url;

  group('photo renewal', () {
    test('101 photos renew in two requests of at most 100', () async {
      for (var i = 0; i < 101; i++) {
        server.photos['update-$i'] = servedPhoto('update-$i', pinId: 'pin-$i');
      }
      final urls = await Future.wait([
        for (var i = 0; i < 101; i++)
          url(_update('update-$i', pinId: 'pin-$i'), _thumbnailRenewal),
      ]);
      expect(urls, [
        for (var i = 0; i < 101; i++)
          'https://images.test/update-$i.thumb.png?signature=fresh',
      ]);
      expect(server.resolved.map((ids) => ids.length), [100, 1]);
      expect(server.requests, 2);
    });

    test('both variants of a photo share one request', () async {
      server.photos['update'] = servedPhoto('update');
      expect(
        await Future.wait([
          url(_update('update'), _thumbnailRenewal),
          url(_update('update'), _fullRenewal),
        ]),
        [
          'https://images.test/update.thumb.png?signature=fresh',
          'https://images.test/update.png?signature=fresh',
        ],
      );
      expect(server.requests, 1);
    });

    test('a pending history answers renewals of both variants', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(
        servedPin('pin'),
        servedPhoto('update', signature: 'old'),
      );
      server.photos['update'] = servedPhoto('update');
      server.historyGate = Completer();
      final history = library.refreshHistory('pin');
      final thumbnail = url(_update('update'), _thumbnailRenewal);
      server.historyGate!.complete();
      await history;
      expect(
        await thumbnail,
        'https://images.test/update.thumb.png?signature=fresh',
      );
      expect(
        await url(_update('update'), _fullRenewal),
        'https://images.test/update.png?signature=fresh',
      );
      expect(server.histories, ['pin']);
      expect(server.requests, 1);
    });

    test('a missing update has no image and never uses the original', () async {
      server.batchUrls['pinImage:pin'] = 'https://images.test/original';
      server.batchUrls['pinImageThumbnail:pin'] = 'https://images.test/thumb';
      expect(await url(_update('gone'), _thumbnailRenewal), isNull);
      expect(await url(_update('gone'), _fullRenewal), isNull);
      expect(server.batched, isEmpty);
    });

    test('only a missing original falls back to the batch', () async {
      server.batchUrls['pinImage:pin'] = 'https://images.test/original';
      expect(
        await url(_original, _fullRenewal),
        'https://images.test/original',
      );
      expect(server.resolved, [
        ['pin'],
      ]);
      expect(server.batched, [
        ['pinImage:pin'],
      ]);
      expect(await url(_original, _thumbnailRenewal), isNull);
    });

    test('a failed renewal uses the batch for originals only', () async {
      server
        ..resolveError = ApiException(503, 'offline')
        ..batchUrls['pinImage:pin'] = 'https://images.test/original';
      expect(
        await url(_original, _fullRenewal),
        'https://images.test/original',
      );
      await expectLater(
        url(_original, _thumbnailRenewal),
        throwsA(isA<ApiException>()),
      );
      final batches = server.batched.length;
      await expectLater(
        url(_update('update'), _fullRenewal),
        throwsA(isA<ApiException>()),
      );
      expect(server.batched, hasLength(batches));
    });

    for (final (name, failBatch, expected)
        in <(String, void Function(), Matcher)>[
          (
            'a rejected batch is passed on',
            () => server.missingBatchStatus = 403,
            isA<BatchReadFailure>().having((e) => e.status, 'status', 403),
          ),
          (
            'a missing batch item keeps the renewal error',
            () => server.missingBatchStatus = 404,
            isA<ApiException>().having((e) => e.code, 'code', 503),
          ),
          (
            'an unreachable batch keeps the renewal error',
            () => server.batchError = ApiException(500, 'batch'),
            isA<ApiException>().having((e) => e.code, 'code', 503),
          ),
        ]) {
      test('after a failed renewal $name', () async {
        server.resolveError = ApiException(503, 'offline');
        failBatch();
        await expectLater(url(_original, _fullRenewal), throwsA(expected));
        expect(server.batched, hasLength(1));
      });
    }

    test('empty URLs count as missing', () async {
      server
        ..photos['pin'] = (servedPhoto('pin')
          ..image = ''
          ..imageThumbnail = '')
        ..photos['update'] = (servedPhoto('update')..image = '')
        ..batchUrls['pinImage:pin'] = 'https://images.test/original'
        ..batchUrls['pinImageThumbnail:pin'] = '';
      expect(await url(_update('update'), _fullRenewal), isNull);
      expect(server.batched, isEmpty);
      expect(
        await url(_original, _fullRenewal),
        'https://images.test/original',
      );
      expect(await url(_original, _thumbnailRenewal), isNull);
      server.resolveError = ApiException(503, 'offline');
      expect(await url(_original, _thumbnailRenewal), isNull);
    });

    test('a later renewal recovers from a transient failure', () async {
      server
        ..photos['update'] = servedPhoto('update')
        ..resolveError = ApiException(503, 'offline');
      await expectLater(
        url(_update('update'), _fullRenewal),
        throwsA(isA<ApiException>()),
      );
      server.resolveError = null;
      expect(
        await url(_update('update'), _fullRenewal),
        'https://images.test/update.png?signature=fresh',
      );
      expect(server.requests, 2);
    });

    test('disposal ends pending renewals without another request', () async {
      server.resolveGate = Completer();
      final update = url(_update('update'), _fullRenewal);
      final original = expectLater(
        url(_original, _fullRenewal),
        throwsA(isA<BatchReadDisposedException>()),
      );
      await Future<void>.delayed(Duration.zero);
      container.dispose();
      expect(await update, isNull);
      await original;
      server.resolveGate!.complete();
      expect(server.requests, 1);
    });
  });

  group('renewed URL publication', () {
    test('an original renewal serves the pin and photo references', () async {
      server.photos['pin'] = servedPhoto('pin');
      final changes = <BatchReadKey>[];
      final subscription = container
          .read(suppliedImageUrlRegistryProvider)
          .changes
          .listen(changes.add);
      addTearDown(subscription.cancel);
      expect(
        await url(_original, _thumbnailRenewal),
        'https://images.test/pin.thumb.png?signature=fresh',
      );
      for (final image in [_original, _update('pin')]) {
        for (final (attempt, name) in [
          (0, 'pin.thumb.png'),
          (1, 'pin.png'),
          (_thumbnailRenewal, 'pin.thumb.png'),
          (_fullRenewal, 'pin.png'),
        ]) {
          expect(
            await url(image, attempt),
            'https://images.test/$name?signature=fresh',
          );
        }
      }
      await Future<void>.delayed(Duration.zero);
      expect(changes, isEmpty);
      expect(server.requests, 1);
    });

    test('a failed URL is dropped for every reference to the photo', () async {
      final registry = container.read(suppliedImageUrlRegistryProvider);
      for (final id in ['pin', 'photo:pin:pin']) {
        registry
          ..register(BatchReadKind.pinImage, 'pin', 'https://images.test/bad')
          ..register(
            BatchReadKind.pinImage,
            'photo:pin:pin',
            'https://images.test/bad',
          )
          ..register(
            BatchReadKind.pinImage,
            'photo:pin:update',
            'https://images.test/good',
          )
          ..invalidate(BatchReadKind.pinImage, id, 'https://images.test/bad');
        expect(registry.lookup(BatchReadKind.pinImage, 'pin'), isNull);
        expect(
          registry.lookup(BatchReadKind.pinImage, 'photo:pin:pin'),
          isNull,
        );
        expect(
          registry.lookup(BatchReadKind.pinImage, 'photo:pin:update'),
          'https://images.test/good',
        );
      }
    });

    test('a grid reuses the URLs renewed while viewing details', () async {
      server.photos['update'] = servedPhoto('update');
      const grid = RemoteImageReference(
        kind: RemoteImageKind.pin,
        id: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://images.test/update.thumb.png?signature=old',
        imageUrl: 'https://images.test/update.png?signature=old',
      );
      await url(grid, _fullRenewal);
      expect(
        await url(grid, 0),
        'https://images.test/update.thumb.png?signature=fresh',
      );
      expect(server.requests, 1);
    });

    test('an update renewal leaves the original unresolved', () async {
      server.photos['update'] = servedPhoto('update');
      await url(_update('update'), _thumbnailRenewal);
      final registry = container.read(suppliedImageUrlRegistryProvider);
      expect(registry.lookup(BatchReadKind.pinImage, 'pin'), isNull);
      expect(registry.lookup(BatchReadKind.pinImageThumbnail, 'pin'), isNull);
    });

    for (final (image, resource) in [
      (_original, 'pin'),
      (_update('update'), 'photo:pin:update'),
    ]) {
      for (final (kind, attempt, suffix) in [
        (BatchReadKind.pinImageThumbnail, 0, '.thumb.png'),
        (BatchReadKind.pinImage, 1, '.png'),
      ]) {
        test(
          'a supplied ${kind.name} of $resource is shown but not renewed',
          () async {
            final id = image.photoId ?? image.id;
            server.photos[id] = servedPhoto(id);
            const supplied = 'https://images.test/sync';
            container
                .read(suppliedImageUrlRegistryProvider)
                .register(kind, resource, supplied);
            final outdated = RemoteImageReference(
              kind: image.kind,
              id: image.id,
              photoId: image.photoId,
              thumbnailUrl: 'https://images.test/older-thumb',
              imageUrl: 'https://images.test/older-full',
            );
            expect(await url(image, attempt), supplied);
            expect(await url(outdated, attempt), supplied);
            expect(server.requests, 0);
            expect(
              await url(outdated, attempt + 2),
              'https://images.test/$id$suffix?signature=fresh',
            );
            expect(server.requests, 1);
          },
        );
      }
    }

    test('sync after a renewal replaces it until the next renewal', () async {
      server.photos['pin'] = servedPhoto('pin');
      final registry = container.read(suppliedImageUrlRegistryProvider);
      final renewed = await url(_original, _fullRenewal);
      registry.register(BatchReadKind.pinImage, 'pin', renewed);
      expect(await url(_original, _fullRenewal), renewed);
      expect(server.requests, 1);
      registry.register(
        BatchReadKind.pinImage,
        'pin',
        'https://images.test/late-sync',
      );
      expect(await url(_original, 1), 'https://images.test/late-sync');
      expect(await url(_original, _fullRenewal), renewed);
      expect(server.requests, 2);
    });

    test('a stale failure keeps the renewed URL', () async {
      server.photos['pin'] = servedPhoto('pin');
      final renewed = (await url(_original, _fullRenewal))!;
      sources.invalidate(_original, 1, 'https://images.test/stale');
      expect(await url(_original, _fullRenewal), renewed);
      expect(server.requests, 1);
      sources.invalidate(_original, 1, renewed);
      server.photos['pin'] = servedPhoto('pin', signature: 'second');
      expect(
        await url(_original, _fullRenewal),
        'https://images.test/pin.png?signature=second',
      );
      expect(server.requests, 2);
    });

    test('a batch fallback is reused by later renewals', () async {
      server.batchUrls['pinImage:pin'] = 'https://images.test/original';
      await url(_original, _fullRenewal);
      expect(
        await url(_original, _fullRenewal),
        'https://images.test/original',
      );
      expect(await url(_original, 1), 'https://images.test/original');
      expect(server.requests, 2);
    });

    test('a joined history counts as a renewal of the asked photo', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(
        servedPin('pin'),
        servedPhoto('pin', signature: 'old'),
      );
      server.photos['pin'] = servedPhoto('pin');
      server.photos['update'] = servedPhoto('update');
      server.historyGate = Completer();
      final history = library.refreshHistory('pin');
      final renewal = url(_original, _thumbnailRenewal);
      server.historyGate!.complete();
      await history;
      await renewal;
      await url(_original, _fullRenewal);
      await url(_update('pin'), _fullRenewal);
      expect(server.requests, 1);
      expect(
        await url(_update('update'), 1),
        'https://images.test/update.png?signature=fresh',
      );
      expect(server.requests, 1);
      await url(_update('update'), _fullRenewal);
      expect(server.requests, 2);
    });

    test(
      'a photo accepted during its renewal keeps the accepted URL',
      () async {
        final library = container.read(photoLibraryProvider);
        server.photos['update'] = servedPhoto('update', signature: 'late');
        server.resolveGate = Completer();
        final renewal = url(_update('update'), _fullRenewal);
        await Future<void>.delayed(Duration.zero);
        await library.accept(servedPin('pin'), servedPhoto('update'));
        server.resolveGate!.complete();
        const accepted = 'https://images.test/update.png?signature=fresh';
        expect(await renewal, accepted);
        expect(await url(_update('update'), _fullRenewal), accepted);
        expect(server.requests, 1);
      },
    );

    test('removing a pin revokes every renewed URL of it', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(servedPin('pin'), servedPhoto('pin'));
      server.photos['pin'] = servedPhoto('pin');
      await url(_original, _fullRenewal);
      await library.removePins(['pin']);
      final registry = container.read(suppliedImageUrlRegistryProvider);
      for (final kind in [
        BatchReadKind.pinImage,
        BatchReadKind.pinImageThumbnail,
      ]) {
        expect(registry.lookup(kind, 'pin'), isNull);
        expect(registry.lookup(kind, 'photo:pin:pin'), isNull);
      }
    });

    test('a joined history cannot republish a removed pin', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(servedPin('pin'), servedPhoto('pin'));
      server.photos['pin'] = servedPhoto('pin');
      server.batchUrls['pinImage:pin'] = 'https://images.test/original';
      final history = library.refreshHistory('pin');
      final renewal = url(_original, _fullRenewal);
      final removal = library.changes.first.then((_) async {
        await Future<void>.microtask(() {});
        await library.removePins(['pin']);
      });
      await Future.wait([history, removal]);
      expect(await renewal, isNull);
      expect(server.batched, isEmpty);
      final registry = container.read(suppliedImageUrlRegistryProvider);
      expect(registry.lookup(BatchReadKind.pinImage, 'pin'), isNull);
    });

    test('a joined history returns the photo accepted meanwhile', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(servedPin('pin'), servedPhoto('update'));
      server.photos['update'] = servedPhoto('update');
      final history = library.refreshHistory('pin');
      final renewal = url(_update('update'), _fullRenewal);
      final accepted = library.changes.first.then((_) async {
        await Future<void>.microtask(() {});
        await library.accept(
          servedPin('pin'),
          servedPhoto('update', signature: 'accepted'),
        );
      });
      await Future.wait([history, accepted]);
      expect(
        await renewal,
        'https://images.test/update.png?signature=accepted',
      );
    });

    test('a denied history never asks the batch for the pin', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(servedPin('pin'), servedPhoto('pin'));
      server
        ..historyError = ApiException(403, 'denied')
        ..batchUrls['pinImage:pin'] = 'https://images.test/original';
      final history = expectLater(
        library.refreshHistory('pin'),
        throwsA(isA<ApiException>()),
      );
      expect(await url(_original, _fullRenewal), isNull);
      await history;
      expect(server.batched, isEmpty);
    });

    for (final (answer, prepare) in <(String, void Function())>[
      ('photo', () => server.photos['pin'] = servedPhoto('pin')),
      ('missing', () {}),
      ('failed', () => server.resolveError = ApiException(503, 'offline')),
    ]) {
      test('a $answer answer after removal never asks the batch', () async {
        final library = container.read(photoLibraryProvider);
        await library.accept(servedPin('pin'), servedPhoto('pin'));
        prepare();
        server
          ..batchUrls['pinImage:pin'] = 'https://images.test/original'
          ..resolveGate = Completer();
        final renewal = url(_original, _fullRenewal);
        await Future<void>.delayed(Duration.zero);
        await library.removePins(['pin']);
        server.resolveGate!.complete();
        expect(await renewal, isNull);
        expect(server.batched, isEmpty);
        expect(
          container
              .read(suppliedImageUrlRegistryProvider)
              .lookup(BatchReadKind.pinImage, 'pin'),
          isNull,
        );
      });
    }

    test('a renewal finishing after removal publishes nothing', () async {
      final library = container.read(photoLibraryProvider);
      await library.accept(servedPin('pin'), servedPhoto('update'));
      server.photos['update'] = servedPhoto('update');
      server.resolveGate = Completer();
      final renewal = url(_update('update'), _fullRenewal);
      await Future<void>.delayed(Duration.zero);
      await library.removePins(['pin']);
      server.resolveGate!.complete();
      expect(await renewal, isNull);
      final registry = container.read(suppliedImageUrlRegistryProvider);
      expect(
        registry.lookup(BatchReadKind.pinImage, 'photo:pin:update'),
        isNull,
      );
    });
  });

  group('a pin removed during a request', () {
    const batchUrl = 'https://images.test/original';
    late PhotoLibrary library;
    late SuppliedImageUrlRegistry registry;

    setUp(() async {
      library = container.read(photoLibraryProvider);
      registry = container.read(suppliedImageUrlRegistryProvider);
      await library.accept(servedPin('pin'), servedPhoto('pin'));
      server.batchUrls['pinImage:pin'] = batchUrl;
    });

    void expectNoUrls() {
      for (final id in ['pin', 'photo:pin:pin']) {
        expect(registry.lookup(BatchReadKind.pinImage, id), isNull);
        expect(registry.lookup(BatchReadKind.pinImageThumbnail, id), isNull);
      }
    }

    Future<void> until(bool Function() condition) async {
      while (!condition()) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    test('stays removed when the renewal was only queued', () async {
      server.photos['pin'] = servedPhoto('pin');
      final renewal = url(_original, _fullRenewal);
      final removal = library.removePins(['pin']);
      expect(await renewal, isNull);
      await removal;
      expect(library.history('pin'), isEmpty);
      expect(server.batched, isEmpty);
      expectNoUrls();
    });

    test('stays removed when the batch is already running', () async {
      server.batchGate = Completer();
      final renewal = url(_original, _fullRenewal);
      await until(() => server.batched.isNotEmpty);
      await library.removePins(['pin']);
      server.batchGate!.complete();
      expect(await renewal, isNull);
      expectNoUrls();
    });

    test('stays removed when the running batch fails', () async {
      server
        ..batchGate = Completer()
        ..batchError = ApiException(500, 'batch');
      final renewal = url(_original, _fullRenewal);
      await until(() => server.batched.isNotEmpty);
      await library.removePins(['pin']);
      server.batchGate!.complete();
      expect(await renewal, isNull);
    });

    test('stays removed when another reader runs the batch', () async {
      server.batchGate = Completer();
      final read = container
          .read(batchReadCoalescerProvider)
          .readKey(const BatchReadKey(BatchReadKind.pinImage, 'pin'));
      await library.removePins(['pin']);
      server.batchGate!.complete();
      expect((await read).imageUrl, batchUrl);
      expectNoUrls();
    });

    test('can come back before its renewal answers', () async {
      server.resolveGate = Completer();
      final renewal = url(_original, _fullRenewal);
      await Future<void>.delayed(Duration.zero);
      await library.removePins(['pin']);
      await library.accept(
        servedPin('pin'),
        servedPhoto('pin', signature: 'back'),
        startedAt: library.beginWrite(),
      );
      server.resolveGate!.complete();
      const back = 'https://images.test/pin.png?signature=back';
      expect(await renewal, back);
      expect(await url(_original, 1), back);
    });

    test('can come back without URLs while the batch runs', () async {
      server.batchGate = Completer();
      final renewal = url(_original, _fullRenewal);
      await until(() => server.batched.isNotEmpty);
      await library.removePins(['pin']);
      await library.ingestOriginals([
        PinWithOptionalImageDto(
          id: 'pin',
          latitude: 0,
          longitude: 0,
          creationDate: DateTime.utc(2026),
          creationUser: 'alice',
          groupId: 'group',
        ),
      ]);
      server.batchGate!.complete();
      expect(await renewal, batchUrl);
      expect(registry.lookup(BatchReadKind.pinImage, 'pin'), batchUrl);
    });

    test('is asked for again by an image shown after a rejoin', () async {
      await library.removeGroup('group');
      expectNoUrls();
      library.restoreGroupAccess('group', startedAt: library.beginWrite());
      server.photos['pin'] = servedPhoto('pin');
      const fresh = 'https://images.test/pin.png?signature=fresh';
      expect(await url(_original, 1), fresh);
      expect(registry.lookup(BatchReadKind.pinImage, 'pin'), fresh);
    });

    test('is asked for again when only the batch knows it', () async {
      await library.removePins(['pin']);
      expect(await url(_original, _fullRenewal), batchUrl);
      expect(registry.lookup(BatchReadKind.pinImage, 'pin'), batchUrl);
    });

    test('is asked for again by the next login', () async {
      await library.removePins(['pin']);
      container.updateOverrides(
        imageUrlOverrides(
          server,
          container.read(accountDatabaseProvider),
          refreshToken: 'two',
        ),
      );
      final next = container.read(remoteImageSourcesProvider);
      expect((await next.resolve(_original, attempt: 1))?.url, batchUrl);
    });
  });
}
