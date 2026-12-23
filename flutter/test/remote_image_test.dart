import 'dart:async';

import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/pin_image_placeholder.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

import 'support/batch_read.dart';
import 'support/pin_image_test_cache.dart';

void main() {
  late PinImageTestCache cache;
  late RemoteImageSources pins;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    cache = PinImageTestCache()..install();
    pins = createTestImageSources();
  });
  tearDown(() => cache.dispose());

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 16; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> mount(WidgetTester tester, {bool reduceMotion = false}) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduceMotion),
              child: const SizedBox(
                width: 200,
                height: 300,
                child: RemoteImage(
                  image: RemoteImageReference(
                    kind: RemoteImageKind.pin,
                    id: 'pin',
                    photoId: 'photo',
                    thumbnailUrl: 'https://test/thumb',
                    imageUrl: 'https://test/full',
                  ),
                  policy: RemoteImagePolicy.previewThenFull,
                ),
              ),
            ),
          ),
        ),
      );
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  }

  double visibleOpacity(WidgetTester tester, [Finder? target]) {
    final raw = target ?? find.byType(RawImage).last;
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    var opacity = 1.0;
    RenderObject? node = tester.renderObject(raw);
    while (node != null) {
      if (node is RenderAnimatedOpacity) opacity *= node.opacity.value;
      if (node is RenderOpacity) opacity *= node.opacity;
      node = node.parent;
    }
    return opacity;
  }

  testWidgets(
    'a batch of decoded thumbnails fades in instead of appearing in one frame',
    (tester) async {
      final batch = Completer<void>();
      for (var index = 0; index < 3; index++) {
        cache.gates['https://test/thumb$index'] = batch;
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
          child: MaterialApp(
            home: Row(
              children: [
                for (var index = 0; index < 3; index++)
                  SizedBox.square(
                    dimension: 100,
                    child: RemoteImage(
                      image: RemoteImageReference(
                        kind: RemoteImageKind.pin,
                        id: 'pin$index',
                        thumbnailUrl: 'https://test/thumb$index',
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await frames(tester);
      expect(find.byType(RawImage), findsNothing);
      batch.complete();
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.byType(RawImage).evaluate().length == 3) break;
      }
      expect(find.byType(RawImage), findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(visibleOpacity(tester, find.byType(RawImage).at(i)), 0);
      }
      await tester.pump(const Duration(milliseconds: 120));
      for (var i = 0; i < 3; i++) {
        expect(
          visibleOpacity(tester, find.byType(RawImage).at(i)),
          inExclusiveRange(0, 1),
        );
      }
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 3; i++) {
        expect(visibleOpacity(tester, find.byType(RawImage).at(i)), 1);
      }
      await finish(tester);
    },
  );

  for (final kind in RemoteImageKind.values) {
    testWidgets(
      'a cached $kind remounts without a placeholder or repeated fade',
      (tester) async {
        var shown = true;
        Widget view() => ProviderScope(
          overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
          child: MaterialApp(
            home: Center(
              child: SizedBox.square(
                dimension: 100,
                child: shown
                    ? RemoteImage(
                        image: RemoteImageReference(
                          kind: kind,
                          id: 'pin',
                          photoId: 'photo',
                          thumbnailUrl: 'https://test/thumb',
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpWidget(view());
        await frames(tester);
        shown = false;
        await tester.pumpWidget(view());
        await tester.pump();
        shown = true;
        await tester.pumpWidget(view());
        expect(find.byType(RawImage), findsOneWidget);
        expect(visibleOpacity(tester), 1);
        expect(cache.urls, ['https://test/thumb']);
        await finish(tester);
      },
    );
  }

  testWidgets('metadata refresh keeps the decoded image fully visible', (
    tester,
  ) async {
    var signature = 'old';
    Widget view() => ProviderScope(
      overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
      child: MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 100,
            child: RemoteImage(
              image: RemoteImageReference(
                kind: RemoteImageKind.pin,
                id: 'pin',
                photoId: 'photo',
                thumbnailUrl: 'https://test/thumb?signature=$signature',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(view());
    await frames(tester);
    final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
    signature = 'new';
    await tester.pumpWidget(view());
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      expect(visibleOpacity(tester), 1);
      expect(
        tester
            .widget<RawImage>(find.byType(RawImage).last)
            .image!
            .isCloneOf(pixels),
        isTrue,
      );
    }
    expect(cache.urls, ['https://test/thumb?signature=old']);
    await finish(tester);
  });

  for (final policy in RemoteImagePolicy.values) {
    for (final fails in [false, true]) {
      testWidgets(
        '$policy metadata replacement retains pixels (failure: $fails)',
        (tester) async {
          var path = 'offline';
          final replacement = Completer<void>();
          cache.gates['https://test/online'] = replacement;
          Widget view() => ProviderScope(
            overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
            child: MaterialApp(
              home: Center(
                child: SizedBox.square(
                  dimension: 100,
                  child: RemoteImage(
                    image: RemoteImageReference(
                      kind: RemoteImageKind.pin,
                      id: 'pin',
                      photoId: 'photo',
                      thumbnailUrl: 'https://test/$path',
                      imageUrl: 'https://test/$path',
                    ),
                    policy: policy,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpWidget(view());
          await frames(tester);
          final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
          path = 'online';
          await tester.pumpWidget(view());
          await frames(tester);
          expect(find.byType(RawImage), findsOneWidget);
          expect(visibleOpacity(tester), 1);
          expect(
            tester
                .widget<RawImage>(find.byType(RawImage))
                .image!
                .isCloneOf(pixels),
            isTrue,
          );
          replacement.complete();
          if (fails) cache.statuses['https://test/online'] = 404;
          await frames(tester);
          expect(cache.urls.toSet(), {
            'https://test/offline',
            'https://test/online',
          });
          expect(cache.urls.length, lessThanOrEqualTo(3));
          expect(visibleOpacity(tester), 1);
          expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
          if (fails) {
            expect(
              tester
                  .widget<RawImage>(find.byType(RawImage))
                  .image!
                  .isCloneOf(pixels),
              isTrue,
            );
            final downloads = cache.urls.length;
            await tester.pump(const Duration(seconds: 30));
            expect(cache.urls.length, downloads);
          } else {
            expect(
              tester
                  .widget<RawImage>(find.byType(RawImage))
                  .image!
                  .isCloneOf(pixels),
              isFalse,
            );
          }
          await finish(tester);
        },
      );
    }
  }

  Finder variant(String name) => find.byWidgetPredicate(
    (widget) =>
        widget is CachedNetworkImage && widget.imageUrl == 'https://test/$name',
  );
  for (final kind in [RemoteImageKind.user, RemoteImageKind.group]) {
    testWidgets(
      'an ID-only $kind updates from sync without clearing its frame',
      (tester) async {
        final batchKind = kind == RemoteImageKind.user
            ? BatchReadKind.userImageSmall
            : BatchReadKind.groupImageSmall;
        pins.registry.register(batchKind, 'resource', 'https://test/offline');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
            child: MaterialApp(
              home: Center(
                child: SizedBox.square(
                  dimension: 100,
                  child: RemoteImage(
                    image: RemoteImageReference(kind: kind, id: 'resource'),
                  ),
                ),
              ),
            ),
          ),
        );
        await frames(tester);
        final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
        pins.registry.register(
          batchKind,
          'resource',
          'https://test/offline?signature=new',
        );
        await frames(tester);
        expect(visibleOpacity(tester), 1);
        expect(cache.urls, ['https://test/offline']);
        final online = Completer<void>();
        cache.gates['https://test/online'] = online;
        pins.registry.register(batchKind, 'resource', 'https://test/online');
        await frames(tester);
        expect(cache.urls, contains('https://test/online'));
        expect(visibleOpacity(tester), 1);
        expect(
          tester
              .widget<RawImage>(find.byType(RawImage))
              .image!
              .isCloneOf(pixels),
          isTrue,
        );
        online.complete();
        await frames(tester);
        expect(
          tester
              .widget<RawImage>(find.byType(RawImage))
              .image!
              .isCloneOf(pixels),
          isFalse,
        );
        final latest = tester.widget<RawImage>(find.byType(RawImage)).image!;
        cache.statuses['https://test/retry'] = 403;
        pins.registry.register(batchKind, 'resource', 'https://test/retry');
        await frames(tester);
        expect(
          tester
              .widget<RawImage>(find.byType(RawImage))
              .image!
              .isCloneOf(latest),
          isTrue,
        );
        final downloads = cache.urls.length;
        cache.statuses['https://test/retry'] = 200;
        pins.registry.register(batchKind, 'resource', 'https://test/retry');
        await frames(tester);
        expect(cache.urls.length, greaterThan(downloads));
        expect(
          tester
              .widget<RawImage>(find.byType(RawImage))
              .image!
              .isCloneOf(latest),
          isFalse,
        );
        await finish(tester);
      },
    );
  }
  testWidgets(
    'late online metadata revives a failed replacement without blanking its retained image',
    (tester) async {
      var path = 'offline';
      cache.statuses['https://test/expired'] = 403;
      Widget view() => ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: MaterialApp(
          home: Center(
            child: SizedBox.square(
              dimension: 100,
              child: RemoteImage(
                image: RemoteImageReference(
                  kind: RemoteImageKind.pin,
                  id: 'pin',
                  thumbnailUrl: 'https://test/$path',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view());
      await frames(tester);
      final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
      path = 'expired';
      await tester.pumpWidget(view());
      await frames(tester);
      expect(visibleOpacity(tester), 1);
      final online = Completer<void>();
      cache.gates['https://test/online'] = online;
      pins.registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin',
        'https://test/online',
      );
      await frames(tester);
      expect(cache.urls, contains('https://test/online'));
      expect(visibleOpacity(tester), 1);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isTrue,
      );
      online.complete();
      await frames(tester);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isFalse,
      );
      await finish(tester);
    },
  );
  testWidgets(
    'online metadata during fallback restarts at the corrected thumbnail',
    (tester) async {
      var path = 'offline';
      final expired = Completer<void>();
      cache.statuses['https://test/expired'] = 403;
      cache.gates['https://test/expired'] = expired;
      Widget view() => ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: MaterialApp(
          home: Center(
            child: SizedBox.square(
              dimension: 100,
              child: RemoteImage(
                image: RemoteImageReference(
                  kind: RemoteImageKind.pin,
                  id: 'pin',
                  thumbnailUrl: 'https://test/$path',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view());
      await frames(tester);
      final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
      path = 'expired';
      await tester.pumpWidget(view());
      await frames(tester);
      expired.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      final online = Completer<void>();
      cache.gates['https://test/online'] = online;
      pins.registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin',
        'https://test/online',
      );
      await frames(tester);
      expect(cache.urls, contains('https://test/online'));
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isTrue,
      );
      expect(visibleOpacity(tester), 1);
      online.complete();
      await frames(tester);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isFalse,
      );
      await finish(tester);
    },
  );
  Future<void> decodeFull(WidgetTester tester, Completer<void> full) async {
    full.complete();
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find
          .descendant(of: variant('full'), matching: find.byType(RawImage))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'full photo fades over its thumbnail before releasing the preview',
    (tester) async {
      final full = Completer<void>();
      cache.gates['https://test/full'] = full;
      await mount(tester);
      await frames(tester);
      await decodeFull(tester, full);
      final layer = find.ancestor(
        of: variant('full'),
        matching: find.byType(AnimatedOpacity),
      );
      expect(variant('thumb'), findsOneWidget);
      expect(
        tester.renderObject<RenderAnimatedOpacity>(layer).opacity.value,
        0,
      );
      await tester.pump(const Duration(milliseconds: 120));
      final opacity = tester
          .renderObject<RenderAnimatedOpacity>(layer)
          .opacity
          .value;
      expect(opacity, greaterThan(0));
      expect(opacity, lessThan(1));
      expect(variant('thumb'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(
        tester.renderObject<RenderAnimatedOpacity>(layer).opacity.value,
        1,
      );
      expect(variant('thumb'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('reduced motion replaces the preview without an animated fade', (
    tester,
  ) async {
    final full = Completer<void>();
    cache.gates['https://test/full'] = full;
    await mount(tester, reduceMotion: true);
    await frames(tester);
    await decodeFull(tester, full);
    final layer = find.ancestor(
      of: variant('full'),
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.renderObject<RenderAnimatedOpacity>(layer).opacity.value, 1);
    expect(variant('thumb'), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'keeps a decoded thumbnail visible until the full photo arrives',
    (tester) async {
      final full = Completer<void>();
      cache.gates['https://test/full'] = full;
      await mount(tester);
      await frames(tester);
      expect(
        cache.urls,
        containsAll(['https://test/thumb', 'https://test/full']),
      );
      final preview = find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is CachedNetworkImage &&
              widget.imageUrl.endsWith('/thumb'),
        ),
        matching: find.byType(RawImage),
      );
      expect(tester.widget<RawImage>(preview).image, isNotNull);
      full.complete();
      await frames(tester);
      expect(
        tester
            .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .map((image) => image.imageUrl),
        ['https://test/full'],
      );
      final displayed = tester.widget<Image>(find.byType(Image).last);
      expect(displayed.image, isA<ResizeImage>());
      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'retains a successful preview after all full-photo attempts fail',
    (tester) async {
      cache.statuses['https://test/full'] = 403;
      await mount(tester);
      await frames(tester);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      final preview = find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is CachedNetworkImage &&
              widget.imageUrl.endsWith('/thumb'),
        ),
        matching: find.byType(RawImage),
      );
      expect(tester.widget<RawImage>(preview).image, isNotNull);
      final count = cache.urls.length;
      await tester.pump(const Duration(seconds: 30));
      expect(cache.urls.length, count);
      await finish(tester);
    },
  );

  testWidgets('failing variants stop after one independent renewal each', (
    tester,
  ) async {
    var renewals = 0;
    for (final name in ['thumb', 'full', 'renewed-thumb', 'renewed-full']) {
      cache.statuses['https://test/$name'] = 403;
    }
    pins = RemoteImageSources(
      registry: pins.registry,
      batch: pins.batch,
      namespace: pins.namespace,
      renewPhoto: (id) async {
        renewals++;
        return PinPhotoDto(
          id: id,
          pinId: 'pin',
          contributorUsername: 'a',
          observedAt: DateTime(2026),
          isOriginal: false,
          image: 'https://test/renewed-full',
          imageThumbnail: 'https://test/renewed-thumb',
        );
      },
    );
    await mount(tester);
    await frames(tester);
    await tester.pump(const Duration(seconds: 30));
    expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
    expect(cache.urls, hasLength(4));
    expect(cache.urls.toSet(), {
      'https://test/thumb',
      'https://test/full',
      'https://test/renewed-thumb',
      'https://test/renewed-full',
    });
    expect(renewals, 2);
    await finish(tester);
  });

  testWidgets('a display recovers from a batch URL marked as renewed', (
    tester,
  ) async {
    const bad = 'https://test/batch.png?signature=bad';
    const good = 'https://test/batch.png?signature=good';
    cache.statuses[bad] = 403;
    final registry = SuppliedImageUrlRegistry();
    final batch = BatchReadCoalescer(
      window: Duration.zero,
      read: (items) async => [
        for (final item in items)
          BatchReadResult(
            kind: batchResultKind(item.kind),
            id: item.id,
            status: 200,
            imageUrl: bad,
          ),
      ],
      onResult: registry.registerBatchResult,
    );
    addTearDown(registry.dispose);
    addTearDown(batch.dispose);
    var renewals = 0;
    pins = RemoteImageSources(
      registry: registry,
      batch: batch,
      namespace: 'login',
      renewPhoto: (id) async {
        if (++renewals < 3) return null;
        return PinPhotoDto(
          id: id,
          pinId: id,
          contributorUsername: 'a',
          observedAt: DateTime(2026),
          isOriginal: true,
          image: good,
          imageThumbnail: good,
        );
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: const MaterialApp(
          home: SizedBox.square(
            dimension: 100,
            child: RemoteImage(
              image: RemoteImageReference(kind: RemoteImageKind.pin, id: 'pin'),
            ),
          ),
        ),
      ),
    );
    await frames(tester);
    expect(cache.urls, [bad, bad, good]);
    expect(renewals, 3);
    expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
    await finish(tester);
  });

  testWidgets('renews the full photo while leaving its preview visible', (
    tester,
  ) async {
    cache.statuses['https://test/full'] = 403;
    final renewed = Completer<void>();
    cache.gates['https://test/renewed'] = renewed;
    pins = RemoteImageSources(
      registry: pins.registry,
      batch: pins.batch,
      namespace: pins.namespace,
      renewPhoto: (id) async => PinPhotoDto(
        id: id,
        pinId: 'pin',
        contributorUsername: 'a',
        observedAt: DateTime(2026),
        isOriginal: false,
        image: 'https://test/renewed',
        imageThumbnail: 'https://test/thumb',
      ),
    );
    await mount(tester);
    await frames(tester);
    expect(cache.urls, contains('https://test/renewed'));
    expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
    renewed.complete();
    await frames(tester);
    expect(
      tester
          .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .map((image) => image.imageUrl),
      ['https://test/renewed'],
    );
    await finish(tester);
  });

  testWidgets('a mounted original recovers when sync supplies metadata later', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: const MaterialApp(
          home: SizedBox.square(
            dimension: 100,
            child: RemoteImage(
              image: RemoteImageReference(
                kind: RemoteImageKind.pin,
                id: 'cold',
              ),
            ),
          ),
        ),
      ),
    );
    await frames(tester);
    expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
    pins.registry.register(
      BatchReadKind.pinImageThumbnail,
      'cold',
      'https://test/late-thumb',
    );
    await frames(tester);
    expect(cache.urls, contains('https://test/late-thumb'));
    expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'new photo metadata recovers a previously failed progressive display',
    (tester) async {
      var suffix = 'missing';
      Widget view() => ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: MaterialApp(
          home: SizedBox.square(
            dimension: 100,
            child: RemoteImage(
              image: RemoteImageReference(
                kind: RemoteImageKind.pin,
                id: 'pin',
                photoId: 'photo',
                thumbnailUrl: 'https://test/$suffix-thumb',
                imageUrl: 'https://test/$suffix-full',
              ),
              policy: RemoteImagePolicy.previewThenFull,
            ),
          ),
        ),
      );
      cache.statuses['https://test/missing-thumb'] = 404;
      cache.statuses['https://test/missing-full'] = 404;
      await tester.pumpWidget(view());
      await frames(tester);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      suffix = 'recovered';
      await tester.pumpWidget(view());
      await frames(tester);
      expect(cache.urls, contains('https://test/recovered-full'));
      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'a signature-only update keeps decoded pixels during URL resolution',
    (tester) async {
      var signature = 'old';
      Widget view() => ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: MaterialApp(
          home: SizedBox.square(
            dimension: 100,
            child: RemoteImage(
              image: RemoteImageReference(
                kind: RemoteImageKind.pin,
                id: 'pin',
                photoId: 'photo',
                thumbnailUrl: 'https://test/stable-thumb?signature=$signature',
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view());
      await frames(tester);
      final decoded = tester.widget<RawImage>(find.byType(RawImage)).image;
      expect(decoded, isNotNull);
      signature = 'new';
      await tester.pumpWidget(view());
      expect(
        tester
            .widget<RawImage>(find.byType(RawImage))
            .image!
            .isCloneOf(decoded!),
        isTrue,
      );
      await frames(tester);
      expect(cache.urls, ['https://test/stable-thumb?signature=old']);
      await finish(tester);
    },
  );

  testWidgets(
    'an avatar replacement reloads pixels at an unchanged object URL',
    (tester) async {
      final container = ProviderContainer(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: SizedBox.square(
              dimension: 80,
              child: RemoteImage(
                image: RemoteImageReference(
                  kind: RemoteImageKind.user,
                  id: 'user',
                  thumbnailUrl: 'https://test/avatar',
                ),
              ),
            ),
          ),
        ),
      );
      await frames(tester);
      expect(cache.urls, ['https://test/avatar']);
      final pixels = tester.widget<RawImage>(find.byType(RawImage)).image!;
      final replacement = Completer<void>();
      cache.gates['https://test/avatar'] = replacement;
      await tester.runAsync(
        () => container
            .read(imageContentRevisionsProvider.notifier)
            .replace('user:user'),
      );
      await frames(tester);
      expect(visibleOpacity(tester), 1);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isTrue,
      );
      replacement.complete();
      await frames(tester);
      expect(cache.urls, ['https://test/avatar', 'https://test/avatar']);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(pixels),
        isFalse,
      );
      await finish(tester);
    },
  );

  test(
    'SuppliedImageUrlRegistry.watchKeys only notifies matching id and kind',
    () async {
      final registry = SuppliedImageUrlRegistry();
      addTearDown(registry.dispose);
      final received = <BatchReadKey>[];
      final sub = registry
          .watchKeys('pin-a', const {
            BatchReadKind.pinImageThumbnail,
            BatchReadKind.pinImage,
          })
          .listen(received.add);
      addTearDown(sub.cancel);

      registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin-b',
        'https://test/b',
      );
      registry.register(
        BatchReadKind.userImageSmall,
        'pin-a',
        'https://test/user-a',
      );
      registry.register(
        BatchReadKind.pinImageThumbnail,
        'pin-a',
        'https://test/a-thumb',
      );
      await Future<void>.delayed(Duration.zero);

      expect(received, [
        const BatchReadKey(BatchReadKind.pinImageThumbnail, 'pin-a'),
      ]);
    },
  );

  testWidgets('PinImagePlaceholder reuses value-equal cached ImageProvider', (
    tester,
  ) async {
    const hash = 'L6PZfSi_.AyE_3t7';
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            SizedBox.square(
              dimension: 64,
              child: PinImagePlaceholder(blurhash: hash),
            ),
            SizedBox.square(
              dimension: 64,
              child: PinImagePlaceholder(blurhash: hash),
            ),
          ],
        ),
      ),
    );
    await frames(tester);

    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images.length, 2);
    expect(images[0].image, equals(images[1].image));
    expect(images[0].gaplessPlayback, isTrue);
  });

  testWidgets(
    'RemoteImage pins decoded streams across unmount/remount and clears cleanly',
    (tester) async {
      clearPinnedRemoteImages();
      addTearDown(clearPinnedRemoteImages);
      final widget = ProviderScope(
        overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
        child: const MaterialApp(
          home: SizedBox(
            width: 200,
            height: 200,
            child: RemoteImage(
              image: RemoteImageReference(
                kind: RemoteImageKind.pin,
                id: 'pin-pinned',
                thumbnailUrl: 'https://test/pin-pinned-thumb',
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(widget);
      await frames(tester);
      expect(pinnedRemoteImageCount, greaterThanOrEqualTo(1));
      final firstFrame = tester
          .widget<RawImage>(find.byType(RawImage))
          .image!
          .clone();
      addTearDown(firstFrame.dispose);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(pinnedRemoteImageCount, greaterThanOrEqualTo(1));
      await tester.pumpWidget(widget);
      await frames(tester);
      expect(cache.urls, ['https://test/pin-pinned-thumb']);
      expect(
        tester
            .widget<RawImage>(find.byType(RawImage))
            .image!
            .isCloneOf(firstFrame),
        isTrue,
      );

      clearPinnedRemoteImages();
      expect(pinnedRemoteImageCount, 0);
      await finish(tester);
    },
  );

  for (final policy in RemoteImagePolicy.values) {
    testWidgets(
      '$policy re-fetches when a failed presigned URL is renewed at the same object path',
      (tester) async {
        const expiredThumb = 'https://test/pin.thumb.jpg?X-Amz-Signature=old';
        const renewedThumb = 'https://test/pin.thumb.jpg?X-Amz-Signature=new';
        const expiredFull = 'https://test/pin.png?X-Amz-Signature=old';
        const renewedFull = 'https://test/pin.png?X-Amz-Signature=new';
        cache.statuses[expiredThumb] = 403;
        cache.statuses[expiredFull] = 403;
        pins = RemoteImageSources(
          registry: pins.registry,
          batch: pins.batch,
          namespace: pins.namespace,
          renewPhoto: (id) async => PinPhotoDto(
            id: id,
            pinId: 'pin-same-path',
            contributorUsername: 'a',
            observedAt: DateTime(2026),
            isOriginal: true,
            image: renewedFull,
            imageThumbnail: renewedThumb,
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
            child: MaterialApp(
              home: SizedBox.square(
                dimension: 120,
                child: RemoteImage(
                  image: const RemoteImageReference(
                    kind: RemoteImageKind.pin,
                    id: 'pin-same-path',
                    thumbnailUrl: expiredThumb,
                    imageUrl: expiredFull,
                  ),
                  policy: policy,
                ),
              ),
            ),
          ),
        );
        await frames(tester);
        expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
        expect(find.byType(RawImage), findsWidgets);
        expect(
          cache.urls,
          contains(
            policy == RemoteImagePolicy.thumbnail ? renewedThumb : renewedFull,
          ),
        );
        await finish(tester);
      },
    );
  }

  testWidgets(
    'sibling map pin displays fall back from missing thumbnail to full photo without metadata reset loops',
    (tester) async {
      const missingThumb = 'https://test/legacy.png.thumbnail.jpg?sig=1';
      const fullPhoto = 'https://test/legacy.png?sig=1';
      cache.statuses[missingThumb] = 404;
      var renewCalls = 0;
      pins = RemoteImageSources(
        registry: pins.registry,
        batch: pins.batch,
        namespace: pins.namespace,
        renewPhoto: (id) async {
          renewCalls++;
          final photo = PinPhotoDto(
            id: id,
            pinId: id,
            contributorUsername: 'lr',
            observedAt: DateTime(2023, 2, 12),
            isOriginal: true,
            image: fullPhoto,
            imageThumbnail: missingThumb,
          );
          pins.registry.register(
            BatchReadKind.pinImage,
            id,
            photo.image,
            notify: false,
            renewed: true,
          );
          pins.registry.register(
            BatchReadKind.pinImageThumbnail,
            id,
            photo.imageThumbnail,
            notify: false,
            renewed: true,
          );
          return photo;
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [remoteImageSourcesProvider.overrideWithValue(pins)],
          child: const MaterialApp(
            home: Row(
              children: [
                SizedBox.square(
                  dimension: 56,
                  child: RemoteImage(
                    image: RemoteImageReference(
                      kind: RemoteImageKind.pin,
                      id: 'legacy-pin',
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: 74,
                  child: RemoteImage(
                    image: RemoteImageReference(
                      kind: RemoteImageKind.pin,
                      id: 'legacy-pin',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await frames(tester);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      expect(find.byType(RawImage), findsNWidgets(2));
      expect(renewCalls, 1);
      expect(cache.urls, contains(fullPhoto));
      await finish(tester);
    },
  );

  testWidgets(
    'retry signal revives terminally failed displays without disturbing loaded siblings',
    (tester) async {
      var offline = true;
      final container = ProviderContainer(
        overrides: [
          remoteImageSourcesProvider.overrideWithValue(
            RemoteImageSources(
              registry: pins.registry,
              batch: BatchReadCoalescer(
                window: Duration.zero,
                read: (items) async {
                  if (offline) throw StateError('offline');
                  return [
                    for (final item in items)
                      BatchReadResult(
                        kind: batchResultKind(item.kind),
                        id: item.id,
                        status: 200,
                        imageUrl: 'https://test/${item.id}-recovered',
                      ),
                  ];
                },
              ),
              namespace: pins.namespace,
              renewPhoto: (_) async => null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Row(
              children: [
                SizedBox.square(
                  dimension: 80,
                  child: RemoteImage(
                    image: RemoteImageReference(
                      kind: RemoteImageKind.pin,
                      id: 'loaded-pin',
                      thumbnailUrl: 'https://test/already-loaded',
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: 80,
                  child: RemoteImage(
                    image: RemoteImageReference(
                      kind: RemoteImageKind.pin,
                      id: 'failed-pin',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await frames(tester);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      expect(find.byType(RawImage), findsOneWidget);
      final loadedDownloadsBefore = cache.urls
          .where((u) => u == 'https://test/already-loaded')
          .length;

      offline = false;
      container.read(remoteImageRetrySignalProvider.notifier).trigger();
      await frames(tester);

      expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
      expect(find.byType(RawImage), findsNWidgets(2));
      expect(
        cache.urls.where((u) => u == 'https://test/already-loaded').length,
        loadedDownloadsBefore,
      );
      expect(cache.urls, contains('https://test/failed-pin-recovered'));
      await finish(tester);
    },
  );
}
