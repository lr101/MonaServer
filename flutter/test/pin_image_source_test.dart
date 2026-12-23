import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/pin_image_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';

import 'support/batch_read.dart';

void main() {
  late SuppliedImageUrlRegistry registry;
  late BatchReadCoalescer batch;
  final reads = <BatchReadKind>[];
  var histories = 0;
  late PinImageSources sources;
  setUp(() {
    reads.clear();
    histories = 0;
    registry = SuppliedImageUrlRegistry();
    batch = BatchReadCoalescer(
      window: Duration.zero,
      read: (items) async {
        reads.addAll(items.map((e) => batchReadKind(batchResultKind(e.kind))));
        return [
          for (final item in items)
            BatchReadResult(
              kind: batchResultKind(item.kind),
              id: item.id,
              status: 200,
              imageUrl: 'https://storage.test/fresh/${item.kind.value}',
            ),
        ];
      },
    );
    sources = PinImageSources(
      registry: registry,
      batch: batch,
      namespace: 'session-1',
      getPhotos: (pinId) async {
        histories++;
        return [
          PinPhotoDto(
            id: 'update',
            pinId: pinId,
            contributorUsername: 'a',
            observedAt: DateTime(2026),
            image: 'https://storage.test/full',
            imageThumbnail: 'https://storage.test/thumb',
            isOriginal: false,
          ),
        ];
      },
    );
  });
  tearDown(() {
    registry.dispose();
    batch.dispose();
  });

  test(
    'uses existing thumbnail metadata without a batch or history request',
    () async {
      registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin',
        'https://storage.test/thumb?signature=old',
      );
      final image = await sources.resolve((
        pinId: 'pin',
        photoId: null,
        thumbnailUrl: null,
        imageUrl: null,
        attempt: 0,
      ));
      expect(image?.url, 'https://storage.test/thumb?signature=old');
      expect(reads, isEmpty);
      expect(histories, 0);
    },
  );
  for (final attempt in [0, 1]) {
    test('update attempt $attempt uses fresh shared photo metadata', () async {
      final kind = attempt == 0
          ? BatchReadKind.pinImageThumbnail
          : BatchReadKind.pinImage;
      registry.register(
        kind,
        'photo:pin:update',
        'https://storage.test/fresh?signature=new',
      );
      final image = await sources.resolve((
        pinId: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://storage.test/expired?signature=old',
        imageUrl: 'https://storage.test/expired-full?signature=old',
        attempt: attempt,
      ));
      expect(image?.url, 'https://storage.test/fresh?signature=new');
      expect(histories, 0);
      expect(reads, isEmpty);
    });
  }

  test('returning grid reuses URLs renewed while viewing details', () async {
    const stale = (
      pinId: 'pin',
      photoId: 'update',
      thumbnailUrl: 'https://storage.test/expired-thumb',
      imageUrl: 'https://storage.test/expired-full',
      attempt: 0,
    );
    // The detail display renews the history without replacing the grid's DTO.
    await sources.resolve((
      pinId: stale.pinId,
      photoId: stale.photoId,
      thumbnailUrl: stale.thumbnailUrl,
      imageUrl: stale.imageUrl,
      attempt: 3,
    ));
    expect((await sources.resolve(stale))?.url, 'https://storage.test/thumb');
    expect(histories, 1);
    expect(reads, isEmpty);
  });

  test('full fallback resolves only the full variant', () async {
    final image = await sources.resolve((
      pinId: 'pin',
      photoId: null,
      thumbnailUrl: null,
      imageUrl: null,
      attempt: 1,
    ));
    expect(image?.url, contains('/fresh/'));
    expect(reads, [BatchReadKind.pinImage]);
  });
  test(
    'expired photo URLs are renewed together once for both variants',
    () async {
      const request = (
        pinId: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://storage.test/expired',
        imageUrl: 'https://storage.test/expired-full',
        attempt: 2,
      );
      expect(
        (await sources.resolve(request))?.url,
        'https://storage.test/thumb',
      );
      expect(
        (await sources.resolve((
          pinId: 'pin',
          photoId: 'update',
          thumbnailUrl: null,
          imageUrl: null,
          attempt: 3,
        )))?.url,
        'https://storage.test/full',
      );
      expect(histories, 1);
      expect(reads, isEmpty);
    },
  );
  test(
    'signed URL renewal keeps the decoded cache key stable within a session',
    () async {
      const request = (
        pinId: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://storage.test/thumb?signature=old',
        imageUrl: null,
        attempt: 0,
      );
      final old = await sources.resolve(request);
      final renewed = await sources.resolve((
        pinId: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://storage.test/thumb?signature=new',
        imageUrl: null,
        attempt: 0,
      ));
      expect(renewed?.cacheKey, old?.cacheKey);
      expect(renewed?.url, endsWith('signature=new'));
    },
  );
  test('an absent update never resolves to the original pin photo', () async {
    final image = await sources.resolve((
      pinId: 'pin',
      photoId: 'deleted',
      thumbnailUrl: null,
      imageUrl: null,
      attempt: 2,
    ));
    expect(image, isNull);
    expect(reads, isEmpty);
  });
  test('a failed registry photo URL is bypassed during renewal', () async {
    registry.register(
      BatchReadKind.pinImageThumbnail,
      'photo:pin:update',
      'https://storage.test/expired',
    );
    final image = await sources.resolve((
      pinId: 'pin',
      photoId: 'update',
      thumbnailUrl: 'https://storage.test/expired',
      imageUrl: null,
      attempt: 2,
    ));
    expect(image?.url, 'https://storage.test/thumb');
    expect(histories, 1);
  });
  test('failed history renewal can recover on a later request', () async {
    var calls = 0;
    final recovering = PinImageSources(
      registry: registry,
      batch: batch,
      namespace: 'session',
      getPhotos: (id) async {
        if (++calls == 1) throw StateError('offline');
        return [
          PinPhotoDto(
            id: 'update',
            pinId: id,
            contributorUsername: 'a',
            observedAt: DateTime(2026),
            image: 'https://storage.test/recovered',
            isOriginal: false,
          ),
        ];
      },
    );
    const request = (
      pinId: 'pin',
      photoId: 'update',
      thumbnailUrl: null,
      imageUrl: null,
      attempt: 3,
    );
    await expectLater(recovering.resolve(request), throwsStateError);
    expect(
      (await recovering.resolve(request))?.url,
      'https://storage.test/recovered',
    );
  });

  test(
    'renewPhoto registers silently and falls back to batch for original pins',
    () async {
      final events = <BatchReadKey>[];
      final sub = registry
          .watchKeys('pin-1', {
            BatchReadKind.pinImageThumbnail,
            BatchReadKind.pinImage,
          })
          .listen(events.add);
      addTearDown(sub.cancel);

      final withRenew = PinImageSources(
        registry: registry,
        batch: batch,
        namespace: 'session-1',
        getPhotos: (_) async => const [],
        renewPhoto: (id) async {
          if (id == 'pin-missing') return null;
          if (id == 'pin-err') throw StateError('resolve failed');
          return PinPhotoDto(
            id: id,
            pinId: id,
            contributorUsername: 'a',
            observedAt: DateTime(2026),
            isOriginal: true,
            image: 'https://storage.test/$id/full?sig=fresh',
            imageThumbnail: 'https://storage.test/$id/thumb?sig=fresh',
          );
        },
      );

      final resolved = await withRenew.resolve((
        pinId: 'pin-1',
        photoId: null,
        thumbnailUrl: null,
        imageUrl: null,
        attempt: 0,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(resolved?.url, 'https://storage.test/pin-1/thumb?sig=fresh');
      // Renewal must not emit metadata notifications that reset in-flight stages.
      expect(events, isEmpty);
      expect(
        registry.lookup(BatchReadKind.pinImage, 'pin-1', renewedOnly: true),
        'https://storage.test/pin-1/full?sig=fresh',
      );

      // Missing pin_photos row falls back to /api/v2/batch for original pins.
      final missingFallback = await withRenew.resolve((
        pinId: 'pin-missing',
        photoId: null,
        thumbnailUrl: null,
        imageUrl: null,
        attempt: 0,
      ));
      expect(missingFallback?.url, contains('/fresh/'));
      expect(reads, contains(BatchReadKind.pinImageThumbnail));

      // Transient /photos/resolve failure also falls back to /api/v2/batch.
      reads.clear();
      final errorFallback = await withRenew.resolve((
        pinId: 'pin-err',
        photoId: null,
        thumbnailUrl: null,
        imageUrl: null,
        attempt: 1,
      ));
      expect(errorFallback?.url, contains('/fresh/'));
      expect(reads, [BatchReadKind.pinImage]);
    },
  );

  test(
    'skips expired S3 presigned widget URLs and renews remotely instead',
    () async {
      const expiredSigV4 =
          'https://storage.test/pins/p1.png.thumbnail.jpg'
          '?X-Amz-Date=20240101T000000Z&X-Amz-Expires=900&X-Amz-Signature=old';
      const expiredSigV2 =
          'https://storage.test/pins/p1.png?Expires=1704067200&Signature=old';

      final thumb = await sources.resolve((
        pinId: 'p1',
        photoId: null,
        thumbnailUrl: expiredSigV4,
        imageUrl: expiredSigV2,
        attempt: 0,
      ));
      expect(thumb?.url, contains('/fresh/'));
      expect(reads, [BatchReadKind.pinImageThumbnail]);
    },
  );
}
