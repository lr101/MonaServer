import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/batch_read.dart';
import 'support/image_url_server.dart';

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
        registry: registry,
        batch: batch,
        renewPhoto: (_) async => null,
        namespace: 'login',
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
      final sources = RemoteImageSources(
        registry: registry,
        batch: batch,
        renewPhoto: (_) async => null,
        namespace: 'login',
      );
      final grid = await sources.resolve(
        const RemoteImageReference(
          kind: RemoteImageKind.pin,
          id: 'pin',
          thumbnailUrl: 'https://images.test/thumb?signature=grid',
        ),
        attempt: 0,
      );
      final detail = await sources.resolve(
        const RemoteImageReference(
          kind: RemoteImageKind.pin,
          id: 'pin',
          photoId: 'pin',
          thumbnailUrl: 'https://images.test/thumb',
        ),
        attempt: 0,
      );
      expect(detail?.cacheKey, grid?.cacheKey);
    },
  );

  test('expired presigned URLs of a pin are renewed instead of shown', () async {
    final server = ImageUrlServer()..photos['pin'] = servedPhoto('pin');
    final sources = imageUrlContainer(server).read(remoteImageSourcesProvider);
    const image = RemoteImageReference(
      kind: RemoteImageKind.pin,
      id: 'pin',
      thumbnailUrl:
          'https://storage.test/pins/p1.png.thumbnail.jpg'
          '?X-Amz-Date=20240101T000000Z&X-Amz-Expires=900&X-Amz-Signature=old',
      imageUrl:
          'https://storage.test/pins/p1.png?Expires=1704067200&Signature=old',
    );
    expect(
      (await sources.resolve(image, attempt: 0))?.url,
      'https://images.test/pin.thumb.png?signature=fresh',
    );
    expect(
      (await sources.resolve(image, attempt: 1))?.url,
      'https://images.test/pin.png?signature=fresh',
    );
    expect(server.requests, 1);
  });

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

    const validLongSigV4 =
        'https://s3.test/pins/2.png'
        '?X-Amz-Date=20260601T120000Z&X-Amz-Expires=3600&X-Amz-Signature=long';
    registry.register(BatchReadKind.pinImage, 'p2', validLongSigV4);
    now = DateTime.utc(2026, 6, 1, 12, 45);
    expect(registry.lookup(BatchReadKind.pinImage, 'p2'), validLongSigV4);
    now = DateTime.utc(2026, 6, 1, 12, 59, 31);
    expect(registry.lookup(BatchReadKind.pinImage, 'p2'), isNull);
  });

  test('registerPinImageUrl registers both full and thumbnail URLs', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final pin = PinWithOptionalImageDto(
      id: 'pin-thumb-test',
      creationDate: DateTime.utc(2026, 6),
      latitude: 1,
      longitude: 1,
      creationUser: 'u1',
      groupId: 'g1',
      image: 'https://s3.test/pins/1.png',
      imageThumbnail: 'https://s3.test/pins/1.png.thumbnail.jpg',
    );
    container.read(
      Provider<void>((ref) => registerPinImageUrl(ref, pin)),
    );
    final registry = container.read(suppliedImageUrlRegistryProvider);
    expect(
      registry.lookup(BatchReadKind.pinImage, 'pin-thumb-test'),
      'https://s3.test/pins/1.png',
    );
    expect(
      registry.lookup(BatchReadKind.pinImageThumbnail, 'pin-thumb-test'),
      'https://s3.test/pins/1.png.thumbnail.jpg',
    );
  });

  group('source provider', () {
    late ImageUrlServer server;
    late ProviderContainer container;

    setUp(() {
      server = ImageUrlServer();
      container = imageUrlContainer(server);
    });

    RemoteImageSource? known(RemoteImageReference image, {int attempt = 0}) {
      final subscription = container.listen(
        remoteImageSourceProvider((image: image, attempt: attempt)),
        (_, _) {},
      );
      final state = subscription.read();
      expect(state.hasValue, isTrue);
      subscription.close();
      return state.value;
    }

    Future<RemoteImageSource?> loaded(RemoteImageReference image, int attempt) {
      final provider = remoteImageSourceProvider((
        image: image,
        attempt: attempt,
      ));
      final subscription = container.listen(provider, (_, _) {});
      return container.read(provider.future).whenComplete(subscription.close);
    }

    RemoteImageReference reference(
      RemoteImageKind kind, {
      String signature = 'old',
      String contentRevision = '',
    }) => RemoteImageReference(
      kind: kind,
      id: 'id',
      thumbnailUrl: 'https://images.test/thumb?signature=$signature',
      imageUrl: 'https://images.test/full?signature=$signature#part',
      contentRevision: contentRevision,
    );

    test('cache keys stay readable by files of installed apps', () {
      final login = container.read(imageSessionNamespaceProvider);
      expect(login, hasLength(64));
      const thumb = 'https://images.test/thumb';
      const full = 'https://images.test/full';
      for (final kind in RemoteImageKind.values) {
        final suffix = kind == RemoteImageKind.pin ? '' : '::';
        expect(known(reference(kind))?.cacheKey, '$login:$thumb?#$suffix');
        expect(
          known(reference(kind), attempt: 1)?.cacheKey,
          '$login:$full?#$suffix',
        );
        expect(
          known(reference(kind, contentRevision: 'server'))?.cacheKey,
          '$login:$thumb?#:server:',
        );
      }
    });

    for (final kind in RemoteImageKind.values) {
      test(
        'a known $kind resolves again without loading or requests',
        () async {
          final first = known(reference(kind));
          await container.pump();
          final remounted = known(reference(kind));
          final signed = known(reference(kind, signature: 'new'));
          expect(remounted?.cacheKey, first?.cacheKey);
          expect(signed?.cacheKey, first?.cacheKey);
          expect(signed?.url, endsWith('thumb?signature=new'));
          expect(server.requests, 0);
        },
      );

      test('a replaced $kind changes its key without requests', () async {
        final before = known(reference(kind));
        await container
            .read(imageContentRevisionsProvider.notifier)
            .replace(imageRevisionKey(kind, 'id'));
        final revision = container
            .read(imageContentRevisionsProvider)
            .values
            .single;
        final after = known(reference(kind));
        expect(after?.url, before?.url);
        expect(after?.cacheKey, endsWith('thumb?#::$revision'));
        expect(server.requests, 0);
      });

      test('another login never shares the key of a $kind', () {
        final before = known(reference(kind));
        container.updateOverrides(
          imageUrlOverrides(
            server,
            container.read(accountDatabaseProvider),
            refreshToken: 'two',
          ),
        );
        final after = known(reference(kind));
        expect(after?.url, before?.url);
        expect(after?.cacheKey, isNot(before?.cacheKey));
      });

      test('a $kind without metadata resolves both variants once', () async {
        final small = switch (kind) {
          RemoteImageKind.pin => 'pinImageThumbnail',
          RemoteImageKind.user => 'userImageSmall',
          RemoteImageKind.group => 'groupImageSmall',
          RemoteImageKind.groupPin => 'groupPinImage',
        };
        final full = switch (kind) {
          RemoteImageKind.pin => 'pinImage',
          RemoteImageKind.user => 'userImage',
          RemoteImageKind.group => 'groupImage',
          RemoteImageKind.groupPin => 'groupPinImage',
        };
        server.batchUrls['$small:id'] = 'https://images.test/$small';
        server.batchUrls['$full:id'] = 'https://images.test/$full';
        final image = RemoteImageReference(kind: kind, id: 'id');
        final results = await Future.wait([
          for (final attempt in [0, 1])
            container.read(
              remoteImageSourceProvider((image: image, attempt: attempt))
                  .future,
            ),
        ]);
        expect(results.map((source) => source?.url), [
          'https://images.test/$small',
          'https://images.test/$full',
        ]);
        expect(server.batched, [
          {'$small:id', '$full:id'}.toList(),
        ]);
        expect(known(image)?.url, 'https://images.test/$small');
        expect(server.batched, hasLength(1));
        await loaded(image, 2);
        expect(server.batched, hasLength(kind == RemoteImageKind.pin ? 1 : 2));
      });

      test('a $kind the server does not have resolves to nothing', () async {
        expect(
          await loaded(RemoteImageReference(kind: kind, id: 'gone'), 0),
          isNull,
        );
      });
    }
  });
}
