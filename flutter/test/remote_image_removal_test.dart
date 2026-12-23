import 'dart:async';

import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/failure_reports.dart';
import 'support/image_url_server.dart';
import 'support/pin_image_test_cache.dart';

void main() {
  late PinImageTestCache cache;
  late ImageUrlServer server;
  late ProviderContainer container;
  late PhotoLibrary library;
  setUp(() async {
    PaintingBinding.instance.imageCache.clear();
    cache = PinImageTestCache()..install();
    server = ImageUrlServer()
      ..batchUrls['pinImage:pin'] = 'https://images.test/full'
      ..batchUrls['pinImageThumbnail:pin'] = 'https://images.test/thumb';
    SharedPreferences.setMockInitialValues({});
    container = imageUrlContainer(
      server,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
      ],
    );
    library = container.read(photoLibraryProvider);
    await library.accept(
      servedPin('pin'),
      servedPhoto('pin')
        ..image = null
        ..imageThumbnail = null,
    );
  });
  tearDown(() => cache.dispose());

  for (final policy in RemoteImagePolicy.values) {
    for (final stage in ['renewal', 'batch', 'download']) {
      testWidgets('$policy stops when its pin is removed during the $stage', (
        tester,
      ) async {
        final reports = captureFailureReports();
        final gate = Completer<void>();
        if (stage == 'renewal') server.resolveGate = gate;
        if (stage == 'batch') server.batchGate = gate;
        if (stage == 'download') {
          for (final url in server.batchUrls.values) {
            cache.gates[url!] = gate;
            cache.statuses[url] = 403;
          }
        }
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: SizedBox.square(
                dimension: 100,
                child: RemoteImage(
                  image: const RemoteImageReference(
                    kind: RemoteImageKind.pin,
                    id: 'pin',
                  ),
                  policy: policy,
                ),
              ),
            ),
          ),
        );
        await pumpImageLoads(tester);
        final started = switch (stage) {
          'renewal' => server.resolved,
          'batch' => server.batched,
          _ => cache.urls,
        };
        expect(started, isNotEmpty);
        final requests = server.requests;

        await tester.runAsync(() => library.removePins(['pin']));
        gate.complete();
        await pumpImageLoads(tester);
        await tester.pump(const Duration(seconds: 30));
        await pumpImageLoads(tester);

        expect(server.requests, requests);
        final registry = container.read(suppliedImageUrlRegistryProvider);
        for (final id in ['pin', 'photo:pin:pin']) {
          for (final kind in [
            BatchReadKind.pinImage,
            BatchReadKind.pinImageThumbnail,
          ]) {
            expect(registry.lookup(kind, id), isNull);
          }
        }
        expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
        expect(reports, isEmpty);

        final accepted = library.accept(
          servedPin('pin'),
          servedPhoto('pin', signature: 'back'),
          startedAt: library.beginWrite(),
        );
        await pumpImageLoads(tester);
        expect(await accepted, isTrue);
        expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
        expect(find.byType(RawImage), findsWidgets);
        expect(server.requests, requests);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      });
    }
  }
}
