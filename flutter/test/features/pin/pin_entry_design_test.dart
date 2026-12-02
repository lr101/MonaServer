import 'dart:io';

import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/data/service/pin_image_source.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/map_home/data/map_state.dart';
import 'package:buff_lisa/features/map_home/presentation/selected_pin_card.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/pin/presentation/pin_photo_history.dart';
import 'package:buff_lisa/features/pin/presentation/view_image.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_card_image.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_card_image_header.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_map.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/like_buttons.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:openapi/api.dart';
import 'package:transparent_image/transparent_image.dart';

import '../../support/finders.dart';

import '../../support/pin_image_test_cache.dart';

void main() {
  late PinImageTestCache imageCache;
  setUp(() {
    imageCache = PinImageTestCache()..install();
    PaintingBinding.instance.imageCache.clear();
  });
  tearDown(() async => imageCache.dispose());
  final pin = PinEntity(
    pinId: 'pin',
    latitude: 50.11,
    longitude: 8.68,
    // The card renders relative age, so keep this fixture four days old at
    // render time instead of letting the golden change with the calendar.
    creationDate: DateTime.now().subtract(const Duration(days: 4)),
    creator: 'artist',
    contributorUsername: 'Mara',
    groupId: 'group',
    title: 'Camera study',
    description: 'An illustration from our neighbourhood photo walk. Follow this location to see how the artwork changes over time. The next photograph records a new visit to the same place.',
    lastSynced: DateTime.utc(2026),
    ttl: DateTime.utc(2099),
    onlySession: false,
  );
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('Signika')
          ..addFont(rootBundle.load('assets/fonts/Signika-VariableFont.ttf')))
        .load();
  });
  testWidgets('feed update entries do not show an update glyph', (
    tester,
  ) async {
    final update = pin.withPhotoUpdate(
      PinPhotoDto(
        id: 'update',
        pinId: pin.pinId,
        contributorId: 'artist',
        contributorUsername: 'Mara',
        observedAt: DateTime.utc(2026, 10, 3),
        isOriginal: false,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pinImageSourcesProvider.overrideWithValue(createTestImageSources()),
          remoteImageSourceProvider.overrideWith(
            (ref, request) async => PinImageSource(
              url: 'https://fixture.test/photo.jpg',
              cacheKey:
                  'fixture:${request.image.kind}:${request.image.id}:${request.attempt % 2}',
            ),
          ),
          globalDataServiceProvider.overrideWithValue(
            const GlobalDataDto(userId: null, refreshToken: null, cameras: []),
          ),
          groupMetadataProvider('group')
              .overrideWith((ref) => Stream.value(null)),
          likeServiceProvider('update').overrideWith(_Likes.new),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: FeedCardSubtitle(pin: update, showDescription: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.add_a_photo_outlined), findsNothing);
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);
  });
  for (final dark in [false, true]) {
    for (final detail in [false, true]) {
      testWidgets(
        '${detail ? 'details' : 'feed'} ${dark ? 'dark' : 'light'} design',
        (tester) async {
          tester.view.physicalSize = const Size(390, 1300);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final bytes = File('assets/achievements/photography.jpeg')
              .readAsBytesSync();
          imageCache.defaultBytes = bytes;
          final theme = MaterialTheme(
            ThemeData.light().textTheme.apply(fontFamily: 'Signika'),
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                pinImageSourcesProvider.overrideWithValue(
                  createTestImageSources(),
                ),
                remoteImageSourceProvider.overrideWith(
                  (ref, request) async => PinImageSource(
                    url: 'https://fixture.test/photo.jpg',
                    cacheKey:
                        'fixture:${request.image.kind}:${request.image.id}:${request.attempt % 2}',
                  ),
                ),
                defaultErrorImageProvider.overrideWithValue(bytes),
                getUserProfileSmallProvider('artist')
                    .overrideWith((ref) => Stream.value(bytes)),
                groupProfilePictureSmallByIdProvider('group')
                    .overrideWith((ref) => Stream.value(bytes)),
                feedMapBuilderProvider.overrideWithValue(
                  (pin) => const ColoredBox(
                    color: Color(0xffd9e5d1),
                    child: Center(
                      child: Icon(Icons.map_outlined, color: Color(0xff334533)),
                    ),
                  ),
                ),
                globalDataServiceProvider.overrideWithValue(
                  const GlobalDataDto(
                    userId: 'viewer',
                    refreshToken: null,
                    cameras: [],
                  ),
                ),
                groupMetadataProvider('group').overrideWith(
                  (ref) => Stream.value(
                    GroupEntity(
                      groupId: 'group',
                      name: 'Neighbourhood Art Crew',
                      visibility: 0,
                      userIsMember: true,
                      ttl: DateTime.utc(2099),
                      onlySession: false,
                    ),
                  ),
                ),
                likeServiceProvider('pin').overrideWith(_Likes.new),
                pinByIdProvider('pin').overrideWith((ref) => Stream.value(pin)),
                pinImageBytesProvider('pin')
                    .overrideWith((ref) => Stream.value(bytes)),

                currentLocationProvider.overrideWith(
                  (ref) => const Stream.empty(),
                ),
                pinPhotoHistoryProvider('pin').overrideWith(
                  (ref) => Stream.value([
                    PinPhotoDto(
                      id: 'original',
                      pinId: 'pin',
                      contributorId: 'artist',
                      contributorUsername: 'Mara',
                      observedAt: DateTime.utc(2026, 10),
                      isOriginal: true,
                    ),
                    PinPhotoDto(
                      id: 'update',
                      pinId: 'pin',
                      contributorUsername: 'Noah',
                      caption: 'Still here after the rain.',
                      observedAt: DateTime.utc(2026, 10, 3),
                      isOriginal: false,
                    ),
                  ]),
                ),
              ],
              child: MaterialApp(
                theme: dark ? theme.dark() : theme.light(),
                home: RepaintBoundary(
                  key: const Key('design'),
                  child: detail
                      ? const ViewImage(pinId: 'pin')
                      : Scaffold(
                          appBar: AppBar(title: const Text('Feed')),
                          body: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: FeedCardImage(
                              item: pin,
                              maxHeight: 477,
                              maxWidth: 358,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          );
          await pumpImageLoads(tester);
          await tester.pump(const Duration(seconds: 11));
          await tester.runAsync(() async {
            for (final element in find.byType(Image).evaluate()) {
              await precacheImage((element.widget as Image).image, element);
            }
          });
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 200));
          await pumpImageLoads(tester);
          await tester.pump(const Duration(seconds: 11));
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(FeedCardImageHeader)).height,
            kMinInteractiveDimension,
          );
          await expectLater(
            find.byKey(const Key('design')),
            matchesGoldenFile(
              'goldens/pin-${detail ? 'details' : 'feed'}-${dark ? 'dark' : 'light'}.png',
            ),
          );
        },
      );
    }
  }
  testWidgets('many photo indicators keep a gap around the selected pill', (
    tester,
  ) async {
    final photos = List.generate(
      19,
      (index) => PinPhotoDto(
        id: 'update-$index',
        pinId: 'pin',
        contributorUsername: 'Mara',
        observedAt: DateTime.utc(2026),
        isOriginal: false,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pinImageSourcesProvider.overrideWithValue(createTestImageSources()),
          remoteImageSourceProvider.overrideWith(
            (ref, request) => PinImageSource(
              url: 'https://fixture.test/photo.jpg',
              cacheKey:
                  'fixture:${request.image.kind}:${request.image.id}:${request.attempt % 2}',
            ),
          ),
          defaultErrorImageProvider.overrideWithValue(kTransparentImage),
          groupProfilePictureSmallByIdProvider('group')
              .overrideWith((ref) => Stream.value(kTransparentImage)),
          feedMapBuilderProvider.overrideWithValue(
            (pin) => const ColoredBox(color: Colors.grey),
          ),

          pinPhotoHistoryProvider('pin')
              .overrideWith((ref) => Stream.value(photos)),
          currentLocationProvider.overrideWith((ref) => const Stream.empty()),
          groupMetadataProvider('group')
              .overrideWith((ref) => Stream.value(null)),
          likeServiceProvider('pin').overrideWith(_Likes.new),
          globalDataServiceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'viewer',
              refreshToken: null,
              cameras: [],
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: FeedCardImage(item: pin, maxWidth: 358, maxHeight: 477),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dots = find.byWidgetPredicate(
      (widget) =>
          widget is AnimatedContainer && widget.constraints?.maxHeight == 5,
    );
    void checkGaps() {
      final rects =
          dots
              .evaluate()
              .map((element) => tester.getRect(find.byWidget(element.widget)))
              .toList()
            ..sort((a, b) => a.left.compareTo(b.left));
      expect(rects, hasLength(10));
      for (var i = 1; i < rects.length; i++) {
        expect(
          rects[i].left - rects[i - 1].right,
          greaterThanOrEqualTo(3.9),
          reason: 'Dots $i and ${i + 1} must stay separate',
        );
      }
    }

    checkGaps();
    await tester.tap(findTooltip('Next photo'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Photo 2 of 20'), findsOneWidget);
    await tester.tap(findTooltip('Previous photo'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Photo 1 of 20'), findsOneWidget);
    final controller = tester
        .widget<PageView>(find.byType(PageView))
        .controller!;
    for (final page in [4, 5, 10, 11, 10, 4, 0]) {
      controller.jumpToPage(page);
      await tester.pump();
      for (var frame = 0; frame < 15; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        checkGaps();
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });
  for (final width in [320.0, 800.0]) {
    testWidgets('metadata fits $width with large text', (tester) async {
      tester.view.physicalSize = Size(width, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pinImageSourcesProvider.overrideWithValue(createTestImageSources()),
            remoteImageSourceProvider.overrideWith(
              (ref, request) async => PinImageSource(
                url: 'https://fixture.test/photo.jpg',
                cacheKey:
                    'fixture:${request.image.kind}:${request.image.id}:${request.attempt % 2}',
              ),
            ),
            defaultErrorImageProvider.overrideWithValue(kTransparentImage),
            groupProfilePictureSmallByIdProvider('group')
                .overrideWith((ref) => Stream.value(kTransparentImage)),
            feedMapBuilderProvider.overrideWithValue(
              (pin) => const ColoredBox(color: Colors.grey),
            ),

            pinPhotoHistoryProvider('pin')
                .overrideWith((ref) => Stream.value([])),
            currentLocationProvider.overrideWith((ref) => const Stream.empty()),
            groupMetadataProvider('group')
                .overrideWith((ref) => Stream.value(null)),
            likeServiceProvider('pin').overrideWith(_Likes.new),
            globalDataServiceProvider.overrideWithValue(
              const GlobalDataDto(
                userId: 'viewer',
                refreshToken: null,
                cameras: [],
              ),
            ),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: FeedCardImage(
                    item: pin,
                    maxWidth: width - 32,
                    maxHeight: (width - 32) * 4 / 3,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pumpImageLoads(tester);
      await tester.pump(const Duration(seconds: 11));
      expect(tester.takeException(), isNull);
      expect(findTooltip('Photo information'), findsNothing);
      expect(find.textContaining('50.1100'), findsNothing);
      await pumpImageLoads(tester);
      await tester.pump(const Duration(seconds: 11));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'pin details hides raw coordinates, opens group on row tap, and keeps map actions in menu',
    (tester) async {
      String? navigatedGroupId;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/home',
            name: 'home',
            builder: (context, state) => const Scaffold(body: Text('Home')),
          ),
          GoRoute(
            path: '/',
            builder: (context, state) => const ViewImage(pinId: 'pin'),
          ),
          GoRoute(
            path: '/groups/:id',
            name: 'groupOverview',
            builder: (context, state) {
              navigatedGroupId = state.pathParameters['id'];
              return Scaffold(
                body: Text('Group ${state.pathParameters['id']}'),
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pinImageSourcesProvider.overrideWithValue(createTestImageSources()),
            remoteImageSourceProvider.overrideWith(
              (ref, request) async => PinImageSource(
                url: 'https://fixture.test/photo.jpg',
                cacheKey:
                    'fixture:${request.image.kind}:${request.image.id}:${request.attempt % 2}',
              ),
            ),
            defaultErrorImageProvider.overrideWithValue(kTransparentImage),
            getUserProfileSmallProvider('artist')
                .overrideWith((ref) => Stream.value(kTransparentImage)),
            groupProfilePictureSmallByIdProvider('group')
                .overrideWith((ref) => Stream.value(kTransparentImage)),
            feedMapBuilderProvider.overrideWithValue(
              (pin) => const ColoredBox(color: Colors.grey),
            ),
            globalDataServiceProvider.overrideWithValue(
              const GlobalDataDto(
                userId: 'viewer',
                refreshToken: null,
                cameras: [],
              ),
            ),
            groupMetadataProvider('group').overrideWith(
              (ref) => Stream.value(
                GroupEntity(
                  groupId: 'group',
                  name: 'Neighbourhood Art Crew',
                  visibility: 0,
                  userIsMember: true,
                  ttl: DateTime.utc(2099),
                  onlySession: false,
                ),
              ),
            ),
            likeServiceProvider('pin').overrideWith(_Likes.new),
            pinByIdProvider('pin').overrideWith((ref) => Stream.value(pin)),
            pinImageBytesProvider('pin')
                .overrideWith((ref) => Stream.value(kTransparentImage)),
            currentLocationProvider.overrideWith((ref) => const Stream.empty()),
            pinPhotoHistoryProvider('pin')
                .overrideWith((ref) => Stream.value(const [])),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Raw lat/long coordinates must not be shown on the Pin details canvas.
      expect(find.textContaining('50.1100'), findsNothing);
      expect(find.textContaining('8.6800'), findsNothing);
      // The map is reachable from exactly one place: the options menu.
      expect(find.text('Open on map'), findsNothing);
      expect(find.text('Show on map'), findsNothing);

      // Copy coordinates remains available in the overflow menu.
      await tester.tap(findTooltip('Pin options'));
      await tester.pumpAndSettle();
      expect(find.text('Copy coordinates'), findsOneWidget);
      expect(find.text('Show on map'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Tapping anywhere on the Group row navigates to groupOverview.
      final groupRow = find.text('Neighbourhood Art Crew');
      await tester.ensureVisible(groupRow);
      await tester.pumpAndSettle();
      await tester.tap(groupRow);
      await tester.pumpAndSettle();
      expect(navigatedGroupId, 'group');
      expect(find.text('Group group'), findsOneWidget);

      // "Show on map" closes the whole stack and focuses the pin on the map.
      router.go('/');
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ViewImage)),
      );
      container.read(navigationStateProvider.notifier).setIndex(0);
      await tester.tap(findTooltip('Pin options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show on map'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.byType(ViewImage), findsNothing);
      expect(router.canPop(), isFalse);
      expect(container.read(navigationStateProvider), 2);
      expect(container.read(mapFocusPinProvider)?.pinId, 'pin');
    },
  );
}

class _Likes extends LikeService {
  @override
  Future<PinLikeDto> build(String pinId) async =>
      PinLikeDto(likeCount: 12, likedByUser: false);
}
