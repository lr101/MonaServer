import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';

import 'support/batch_read.dart';

void main() {
  late SuppliedImageUrlRegistry registry;
  late BatchReadCoalescer batch;
  final reads = <BatchReadKind>[];
  var renewals = 0;
  late RemoteImageSources sources;
  setUp(() {
    reads.clear();
    renewals = 0;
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
    sources = RemoteImageSources(
      registry: registry,
      batch: batch,
      namespace: 'session-1',
      renewPhoto: (photoId) async {
        renewals++;
        if (photoId != 'update') return null;
        return PinPhotoDto(
          id: photoId,
          pinId: 'pin',
          contributorUsername: 'a',
          observedAt: DateTime(2026),
          image: 'https://storage.test/full',
          imageThumbnail: 'https://storage.test/thumb',
          isOriginal: false,
        );
      },
    );
  });
  tearDown(() {
    registry.dispose();
    batch.dispose();
  });

  test(
    'uses existing thumbnail metadata without a batch or renewal request',
    () async {
      registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin',
        'https://storage.test/thumb?signature=old',
      );
      final image = await sources.resolve(
        const RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin'),
        attempt: 0,
      );
      expect(image?.url, 'https://storage.test/thumb?signature=old');
      expect(reads, isEmpty);
      expect(renewals, 0);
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
      final image = await sources.resolve(
        const RemoteImageReference(
          kind: RemoteImageKind.pin,
          id: 'pin',
          photoId: 'update',
          thumbnailUrl: 'https://storage.test/expired?signature=old',
          imageUrl: 'https://storage.test/expired-full?signature=old',
        ),
        attempt: attempt,
      );
      expect(image?.url, 'https://storage.test/fresh?signature=new');
      expect(renewals, 0);
      expect(reads, isEmpty);
    });
  }

  test('full fallback resolves only the full variant', () async {
    final image = await sources.resolve(
      const RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin'),
      attempt: 1,
    );
    expect(image?.url, contains('/fresh/'));
    expect(reads, [BatchReadKind.pinImage]);
  });
  test('a failed registry photo URL is bypassed during renewal', () async {
    registry.register(
      BatchReadKind.pinImageThumbnail,
      'photo:pin:update',
      'https://storage.test/expired',
    );
    final image = await sources.resolve(
      const RemoteImageReference(
        kind: RemoteImageKind.pin,
        id: 'pin',
        photoId: 'update',
        thumbnailUrl: 'https://storage.test/expired',
      ),
      attempt: 2,
    );
    expect(image?.url, 'https://storage.test/thumb');
    expect(renewals, 1);
  });
  test(
    'skips expired S3 presigned widget URLs and renews remotely instead',
    () async {
      const expiredSigV4 =
          'https://storage.test/pins/p1.png.thumbnail.jpg'
          '?X-Amz-Date=20240101T000000Z&X-Amz-Expires=900&X-Amz-Signature=old';
      const expiredSigV2 =
          'https://storage.test/pins/p1.png?Expires=1704067200&Signature=old';

      final thumb = await sources.resolve(
        const RemoteImageReference(
          kind: RemoteImageKind.pin,
          id: 'p1',
          thumbnailUrl: expiredSigV4,
          imageUrl: expiredSigV2,
        ),
        attempt: 0,
      );
      expect(thumb?.url, contains('/fresh/'));
      expect(reads, [BatchReadKind.pinImageThumbnail]);
    },
  );
}
