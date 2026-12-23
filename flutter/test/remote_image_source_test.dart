import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/pin_image_source.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/batch_read.dart';

void main() {
  test('an upload revision survives a new provider container', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(first.dispose);
    await first.read(imageContentRevisionsProvider.notifier).replace('user:u');
    final revision = first.read(imageContentRevisionsProvider)['user:u'];
    final restarted = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(restarted.dispose);
    expect(restarted.read(imageContentRevisionsProvider)['user:u'], revision);
    expect(revision, isNotEmpty);
  });

  test(
    'avatar renewal keeps identity while content revisions replace pixels',
    () async {
      final registry = SuppliedImageUrlRegistry();
      final batch = BatchReadCoalescer(
        window: Duration.zero,
        read: (items) async => [
          for (final item in items)
            BatchReadResult(
              kind: batchResultKind(item.kind),
              id: item.id,
              status: 200,
              imageUrl: 'https://images.test/avatar?signature=new',
            ),
        ],
      );
      addTearDown(registry.dispose);
      addTearDown(batch.dispose);
      final sources = RemoteImageSources(
        pins: PinImageSources(
          registry: registry,
          batch: batch,
          renewPhoto: (_) async => null,
          namespace: 'login',
        ),
        registry: registry,
        batch: batch,
      );
      const avatar = RemoteImageReference(
        kind: RemoteImageKind.user,
        id: 'u',
        thumbnailUrl: 'https://images.test/avatar?signature=old',
      );
      final before = await sources.resolve(avatar, attempt: 0);
      final renewed = await sources.resolve(avatar, attempt: 2);
      final replaced = await sources.resolve(
        avatar,
        attempt: 0,
        revision: 'uploaded',
      );
      expect(renewed?.url, endsWith('signature=new'));
      expect(renewed?.cacheKey, before?.cacheKey);
      expect(replaced?.cacheKey, isNot(before?.cacheKey));
    },
  );

  test(
    'grid and detail references share the same pin cache identity',
    () async {
      final registry = SuppliedImageUrlRegistry();
      final batch = BatchReadCoalescer(
        window: Duration.zero,
        read: (_) async => [],
      );
      addTearDown(registry.dispose);
      addTearDown(batch.dispose);
      final pins = PinImageSources(
        registry: registry,
        batch: batch,
        renewPhoto: (_) async => null,
        namespace: 'login',
      );
      final sources = RemoteImageSources(
        pins: pins,
        registry: registry,
        batch: batch,
      );
      final grid = await pins.resolve((
        pinId: 'pin',
        photoId: null,
        thumbnailUrl: 'https://images.test/thumb',
        imageUrl: null,
        attempt: 0,
      ));
      final detail = await sources.resolve(
        const RemoteImageReference(
          kind: RemoteImageKind.pin,
          id: 'pin',
          thumbnailUrl: 'https://images.test/thumb',
        ),
        attempt: 0,
      );
      expect(detail?.cacheKey, grid?.cacheKey);
    },
  );

  test('SuppliedImageUrlRegistry rejects expired presigned URLs and clamps TTL to signature expiry', () {
    var now = DateTime.utc(2026, 6, 1, 12);
    final registry = SuppliedImageUrlRegistry(clock: () => now);
    addTearDown(registry.dispose);

    const expiredSigV4 =
        'https://s3.test/pins/1.png'
        '?X-Amz-Date=20260601T114000Z&X-Amz-Expires=900&X-Amz-Signature=old';
    const nearExpirySigV4 =
        'https://s3.test/pins/1.png'
        '?X-Amz-Date=20260601T114515Z&X-Amz-Expires=900&X-Amz-Signature=soon';
    const validShortSigV4 =
        'https://s3.test/pins/1.png'
        '?X-Amz-Date=20260601T114700Z&X-Amz-Expires=900&X-Amz-Signature=short';

    expect(
      presignedUrlExpiresAt(expiredSigV4),
      DateTime.utc(2026, 6, 1, 11, 55),
    );
    expect(isPresignedUrlExpired(expiredSigV4, now: now), isTrue);
    expect(isPresignedUrlExpired(nearExpirySigV4, now: now), isTrue);
    expect(isPresignedUrlExpired(validShortSigV4, now: now), isFalse);

    registry.register(BatchReadKind.pinImage, 'p1', expiredSigV4);
    expect(registry.lookup(BatchReadKind.pinImage, 'p1'), isNull);

    registry.register(BatchReadKind.pinImage, 'p1', nearExpirySigV4);
    expect(registry.lookup(BatchReadKind.pinImage, 'p1'), isNull);

    registry.register(
      BatchReadKind.pinImage,
      'p1',
      validShortSigV4,
      renewed: true,
    );
    expect(
      registry.lookup(BatchReadKind.pinImage, 'p1', renewedOnly: true),
      validShortSigV4,
    );

    registry.register(BatchReadKind.pinImage, 'p1', validShortSigV4);
    expect(
      registry.lookup(BatchReadKind.pinImage, 'p1', renewedOnly: true),
      validShortSigV4,
    );

    now = DateTime.utc(2026, 6, 1, 12, 1, 31);
    expect(registry.lookup(BatchReadKind.pinImage, 'p1'), isNull);
  });
}
