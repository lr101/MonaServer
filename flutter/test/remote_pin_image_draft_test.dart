import 'dart:async';

import 'package:buff_lisa/data/repository/pending_pin_repository.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/remote_pin_image.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import 'support/pin_image_test_cache.dart';

void main() {
  late PinImageTestCache cache;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    cache = PinImageTestCache()..install();
  });
  tearDown(() => cache.dispose());

  Future<void> mount(
    WidgetTester tester,
    StreamController<Set<String>> pendingIds, {
    String? imageUrl,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        remoteImageSourcesProvider.overrideWithValue(createTestImageSources()),
        pendingPinIdsProvider.overrideWith((_) => pendingIds.stream),
        pendingPinImageProvider('draft')
            .overrideWith((_) async => kTransparentImage),
      ],
      child: MaterialApp(
        home: SizedBox.square(
          dimension: 74,
          child: RemotePinImage(pinId: 'draft', imageUrl: imageUrl),
        ),
      ),
    ),
  );

  testWidgets('a saved post shows its local photo until the upload finishes', (
    tester,
  ) async {
    final pendingIds = StreamController<Set<String>>.broadcast();
    addTearDown(() => unawaited(pendingIds.close()));
    await mount(tester, pendingIds);
    pendingIds.add({'draft'});
    await tester.pump();
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.gaplessPlayback, isTrue);
    expect(find.byType(RemoteImage), findsNothing);

    pendingIds.add(const {});
    await tester.pump();
    await tester.pump();
    expect(find.byType(RemoteImage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('a pin with a server URL never reads the upload outbox', (
    tester,
  ) async {
    final pendingIds = StreamController<Set<String>>.broadcast();
    addTearDown(() => unawaited(pendingIds.close()));
    await mount(tester, pendingIds, imageUrl: 'https://test/full');
    pendingIds.add({'draft'});
    await tester.pump();
    await tester.pump();

    expect(find.byType(RemoteImage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });
}
