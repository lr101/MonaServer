import 'dart:async';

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
}
