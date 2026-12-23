import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_history.dart';
import 'package:buff_lisa/features/pin/presentation/view_image.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_map.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:transparent_image/transparent_image.dart';

import '../../support/batch_read.dart';
import '../../support/finders.dart';
import '../../support/image_url_server.dart';
import '../../support/pin_image_test_cache.dart';

const _bad = 'https://images.test/pin.png?signature=bad';

void main() {
  late SuppliedImageUrlRegistry registry;
  late PinImageTestCache cache;

  setUp(() {
    registry = SuppliedImageUrlRegistry();
    cache = PinImageTestCache()..install();
  });
  tearDown(() async {
    registry.dispose();
    await cache.dispose();
  });

  for (final known in [false, true]) {
    for (final (failure, respond) in <(String, http.Response Function())>[
      ('403', () => http.Response('denied', 403)),
      ('empty', () => http.Response.bytes([], 200)),
      ('unreachable', () => throw http.ClientException('offline')),
    ]) {
      testWidgets(
        'a download that was $failure drops its URL (photo known: $known)',
        (tester) => http.runWithClient(
          () async {
            final photo = servedPhoto('pin')..image = _bad;
            final batch = BatchReadCoalescer(
              window: Duration.zero,
              read: (items) async => [
                for (final item in items)
                  BatchReadResult(
                    kind: batchResultKind(item.kind),
                    id: item.id,
                    status: 200,
                    imageUrl: _bad,
                  ),
              ],
              onResult: registry.registerBatchResult,
            );
            addTearDown(batch.dispose);
            for (final id in ['pin', 'photo:pin:pin']) {
              registry.register(
                BatchReadKind.pinImage,
                id,
                _bad,
                renewed: true,
              );
            }
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  remoteImageSourcesProvider.overrideWithValue(
                    RemoteImageSources(
                      registry: registry,
                      batch: batch,
                      renewPhoto: (_) async => null,
                      namespace: 'login',
                    ),
                  ),
                  photoLibraryProvider.overrideWithValue(_Library([photo])),
                  groupProfilePictureSmallByIdProvider('group')
                      .overrideWith((ref) => Stream.value(kTransparentImage)),
                  feedMapBuilderProvider.overrideWithValue(
                    (pin) => const ColoredBox(color: Colors.grey),
                  ),
                  groupMetadataProvider('group')
                      .overrideWith((ref) => Stream.value(null)),
                  likeServiceProvider('pin').overrideWith(_Likes.new),
                  globalDataServiceProvider.overrideWithValue(
                    const GlobalDataDto(
                      userId: 'alice',
                      refreshToken: null,
                      cameras: [],
                    ),
                  ),
                  defaultErrorImageProvider.overrideWithValue(
                    kTransparentImage,
                  ),
                  pinByIdProvider('pin')
                      .overrideWith((ref) => Stream.value(servedPin('pin'))),
                  currentLocationProvider.overrideWith(
                    (ref) => const Stream.empty(),
                  ),
                  pinPhotoHistoryProvider('pin')
                      .overrideWith((ref) => Stream.value([if (known) photo])),
                ],
                child: const MaterialApp(home: ViewImage(pinId: 'pin')),
              ),
            );
            await pumpImageLoads(tester);
            await tester.tap(findTooltip('Pin options'));
            await pumpImageLoads(tester);
            await tester.tap(find.text('Download photo'));
            await pumpImageLoads(tester);
            expect(
              find.text(
                'Could not download this photo. Check your connection.',
              ),
              findsOneWidget,
            );
            expect(registry.lookup(BatchReadKind.pinImage, 'pin'), isNull);
            if (known) {
              expect(
                registry.lookup(BatchReadKind.pinImage, 'photo:pin:pin'),
                isNull,
              );
            }
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(seconds: 30));
          },
          () => MockClient((request) async {
            expect('${request.url}', _bad);
            return respond();
          }),
        ),
      );
    }
  }
}

class _Library extends Fake implements PhotoLibrary {
  _Library(this.photos);
  final List<PinPhotoDto> photos;

  @override
  Future<List<PinPhotoDto>> refreshHistory(String pinId) async => photos;
}

class _Likes extends LikeService {
  @override
  Future<PinLikeDto> build(String pinId) async =>
      PinLikeDto(likeCount: 0, likedByUser: false);
}
