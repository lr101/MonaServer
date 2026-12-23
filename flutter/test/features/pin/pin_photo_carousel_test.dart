import 'dart:typed_data';

import 'package:buff_lisa/data/service/pin_image_source.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_carousel.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/remote_pin_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:transparent_image/transparent_image.dart';

import '../../support/finders.dart';
import '../../support/pin_image_test_cache.dart';

void main() {
  testWidgets('shows one photo at a time and swipes to the next update', (
    tester,
  ) async {
    var selectedIndex = -1;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pinImageSourcesProvider.overrideWithValue(createTestImageSources()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: 320,
                  child: PinPhotoCarousel(
                    originalImage: Uint8List.fromList(kTransparentImage),
                    onPageChanged: (index) => selectedIndex = index,
                    photos: [
                      PinPhotoDto(
                        id: 'original',
                        pinId: 'pin',
                        contributorUsername: 'maker',
                        observedAt: DateTime.utc(2026),
                        isOriginal: true,
                      ),
                      PinPhotoDto(
                        id: 'update',
                        pinId: 'pin',
                        contributorUsername: 'walker',
                        image: 'https://example.test/update.png',
                        caption: 'Still here today',
                        observedAt: DateTime.utc(2026, 2),
                        isOriginal: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('Photos & updates'), findsOneWidget);
    expect(findTooltip('Show Update 1'), findsOneWidget);
    expect(find.text('Still here today'), findsNothing);
    expect(
      tester.getSize(find.byType(PageView)).height,
      closeTo(tester.getSize(find.byType(PageView)).width * 4 / 3, 0.1),
    );
    final originalImage = tester.widget<Image>(
      find
          .descendant(of: find.byType(PageView), matching: find.byType(Image))
          .last,
    );
    expect(originalImage.image, isA<ResizeImage>());

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('Update 1'), findsOneWidget);
    expect(selectedIndex, 1);
    final update = tester
        .widgetList<RemotePinImage>(find.byType(RemotePinImage))
        .where((image) => image.photoId == 'update');
    expect(update, isNotEmpty);
    expect(update.first.pinId, 'pin');
  });

  testWidgets('shows one original photo when history has no updates', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: 320, child: PinPhotoCarousel(photos: [])),
          ),
        ),
      ),
    );

    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('Photos & updates'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
  });

  testWidgets('opens the selected update after history arrives', (
    tester,
  ) async {
    List<PinPhotoDto> photos = [];
    final sources = createTestImageSources();
    Widget carousel() => ProviderScope(
      overrides: [pinImageSourcesProvider.overrideWithValue(sources)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: PinPhotoCarousel(
                initialPhotoId: 'update',
                photos: photos,
                originalImage: Uint8List.fromList(kTransparentImage),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(carousel());
    expect(find.text('1/1'), findsOneWidget);

    photos = [
      PinPhotoDto(
        id: 'update',
        pinId: 'pin',
        contributorUsername: 'walker',
        observedAt: DateTime.utc(2026, 2),
        isOriginal: false,
      ),
    ];
    await tester.pumpWidget(carousel());
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('Update 1'), findsOneWidget);
    await tester.tap(findTooltip('Previous photo'));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    photos = List.of(photos);
    await tester.pumpWidget(carousel());
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tester.ensureVisible(findTooltip('Show Update 1'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Show Update 1'));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
  });

  testWidgets('stays on the selected update when older ones load', (
    tester,
  ) async {
    PinPhotoDto update(int day) => PinPhotoDto(
      id: 'update-$day',
      pinId: 'pin',
      contributorUsername: 'walker',
      observedAt: DateTime.utc(2026, 2, day),
      isOriginal: false,
    );
    final sources = createTestImageSources();
    final pages = <int>[];
    Widget carousel(List<PinPhotoDto> photos) => ProviderScope(
      overrides: [pinImageSourcesProvider.overrideWithValue(sources)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: PinPhotoCarousel(
                initialPhotoId: 'update-4',
                photos: photos,
                originalImage: Uint8List.fromList(kTransparentImage),
                onPageChanged: pages.add,
              ),
            ),
          ),
        ),
      ),
    );

    // A paged gallery caches only the newest photos of a pin.
    await tester.pumpWidget(carousel([update(3), update(4)]));
    expect(find.text('3/3'), findsOneWidget);

    await tester.pumpWidget(carousel([for (var i = 1; i <= 4; i++) update(i)]));
    await tester.pumpAndSettle();
    expect(find.text('5/5'), findsOneWidget);
    expect(pages.last, 4);
  });
}
