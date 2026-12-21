import 'dart:typed_data';

import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/features/map_home/data/pin_cluster_index.dart';
import 'package:buff_lisa/features/map_home/presentation/fast_map_cluster_layer.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/map_marker_bitmaps.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

PinEntity _pin(
  String id,
  double lat,
  double lng, {
  String groupId = 'group-1',
  bool isGone = false,
}) => PinEntity(
  pinId: id,
  latitude: lat,
  longitude: lng,
  creationDate: DateTime.utc(2026, 1, 1),
  creator: 'user-1',
  groupId: groupId,
  isGone: isGone,
  ttl: DateTime.utc(2099),
  onlySession: false,
);

// Valid 1x1 transparent PNG bytes.
final _tinyPng = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

void main() {
  group('PinClusterIndex', () {
    test(
      'clusters nearby pins at low zoom and separates them at high zoom',
      () {
        final pins = [
          _pin('a', 48.1370, 11.5760),
          _pin('b', 48.1375, 11.5765),
          _pin('c', 48.1500, 11.5900),
        ];
        final index = PinClusterIndex.build(pins, minZoom: 2, maxZoom: 18);

        expect(index.pins.length, 3);
        expect(index.distinctGroupIds, ['group-1']);
        expect(index.pinById('b')?.pinId, 'b');

        // At low zoom all 3 Munich pins collapse into one cluster.
        final lowZoomEntries = <PinClusterEntry>[];
        index.visitVisible(
          zoom: 6,
          minNx: 0,
          maxNx: 1,
          minNy: 0,
          maxNy: 1,
          visit: lowZoomEntries.add,
        );
        expect(lowZoomEntries.length, 1);
        expect(lowZoomEntries.first.count, 3);
        expect(index.pinsInEntry(6, lowZoomEntries.first).length, 3);

        // At zoom 18 all 3 are far enough apart (>44px) to be individual pins.
        final highZoomEntries = <PinClusterEntry>[];
        index.visitVisible(
          zoom: 18,
          minNx: 0,
          maxNx: 1,
          minNy: 0,
          maxNy: 1,
          visit: highZoomEntries.add,
        );
        expect(highZoomEntries.length, 3);
        expect(highZoomEntries.every((e) => !e.isCluster), isTrue);
      },
    );

    test(
      'excludes selected pin in O(1) and resolves remaining pin in a pair',
      () {
        final pins = [
          _pin('a', 48.137154, 11.576124),
          _pin('b', 48.137155, 11.576125),
        ];
        final index = PinClusterIndex.build(pins, minZoom: 2, maxZoom: 18);
        final idxA = index.indexOfPinId('a');
        final entryIdx = index.entryIndexForPin(18, idxA);
        expect(entryIdx, 0);

        final entries = <PinClusterEntry>[];
        index.visitVisible(
          zoom: 18,
          minNx: 0,
          maxNx: 1,
          minNy: 0,
          maxNy: 1,
          visit: entries.add,
        );
        expect(entries.length, 1);
        expect(entries.first.count, 2);

        final remaining = index.remainingPinInPair(18, entries.first, idxA);
        expect(remaining?.pinId, 'b');
        expect(
          index
              .pinsInEntry(18, entries.first, excludedPinIndex: idxA)
              .map((p) => p.pinId),
          ['b'],
        );
      },
    );

    test('filters non-finite coordinates safely', () {
      final index = PinClusterIndex.build([
        _pin('ok', 48.137, 11.576),
        _pin('nan', double.nan, 11.576),
        _pin('inf', 48.137, double.infinity),
      ]);
      expect(index.pins.map((p) => p.pinId), ['ok']);
    });

    test('hitTest resolves single pins, cluster bubbles, and excluded selection', () {
      final camera = MapCamera(
        crs: const Epsg3857(),
        center: const LatLng(48.137154, 11.576124),
        zoom: 15,
        rotation: 0,
        nonRotatedSize: const Size(800, 600),
      );
      final pins = [
        _pin('solo', 48.137154, 11.576124),
        _pin('c1', 48.1400, 11.5800),
        _pin('c2', 48.14001, 11.58001),
      ];
      final index = PinClusterIndex.build(pins, minZoom: 2, maxZoom: 18);

      final soloScreen = camera.latLngToScreenOffset(
        const LatLng(48.137154, 11.576124),
      );
      // Pin is anchored at bottom-center (Alignment.topCenter), so 20px above tip hits it.
      final pinHit = FastMapClusterLayer.hitTest(
        clusterIndex: index,
        selectedPinId: null,
        camera: camera,
        localPosition: soloScreen - const Offset(0, 20),
      );
      expect(pinHit, isA<MapPinHit>());
      expect((pinHit! as MapPinHit).pin.pinId, 'solo');

      // When 'solo' is selected, it is excluded from the cluster layer hitTest.
      final excludedHit = FastMapClusterLayer.hitTest(
        clusterIndex: index,
        selectedPinId: 'solo',
        camera: camera,
        localPosition: soloScreen - const Offset(0, 20),
      );
      expect(excludedHit, isNull);

      final clusterScreen = camera.latLngToScreenOffset(
        const LatLng(48.140005, 11.580005),
      );
      final clusterHit = FastMapClusterLayer.hitTest(
        clusterIndex: index,
        selectedPinId: null,
        camera: camera,
        localPosition: clusterScreen,
      );
      expect(clusterHit, isA<MapClusterBubbleHit>());
      expect((clusterHit! as MapClusterBubbleHit).pins.length, 2);
    });
  });

  group('FastMapClusterLayer widget & semantics', () {
    testWidgets(
      'exposes cluster and pin semantics when semantics are enabled',
      (tester) async {
        MapMarkerBitmaps.clear();
        final semantics = tester.ensureSemantics();

        final pins = [
          _pin('solo', 48.137154, 11.576124),
          _pin('c1', 48.1410, 11.5820),
          _pin('c2', 48.14101, 11.58201),
        ];
        final index = PinClusterIndex.build(pins, minZoom: 2, maxZoom: 18);
        PinEntity? tappedPin;
        List<PinEntity>? tappedCluster;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              defaultErrorImageProvider.overrideWithValue(_tinyPng),
              groupMetadataProvider('group-1').overrideWith(
                (ref) => Stream.value(
                  GroupEntity(
                    groupId: 'group-1',
                    name: 'Test Group',
                    visibility: 0,
                    userIsMember: true,
                    ttl: DateTime.utc(2099),
                    onlySession: false,
                  ),
                ),
              ),
              groupPinDesignCatalogProvider('group-1')
                  .overrideWith((ref) async => null),
              groupProfilePictureSmallByIdProvider('group-1')
                  .overrideWith((ref) => Stream.value(_tinyPng)),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 800,
                  height: 600,
                  child: FlutterMap(
                    options: const MapOptions(
                      initialCenter: LatLng(48.139, 11.579),
                      initialZoom: 15,
                    ),
                    children: [
                      FastMapClusterLayer(
                        clusterIndex: index,
                        selectedPinId: null,
                        onPinTap: (pin) => tappedPin = pin,
                        onClusterTap: (clusterPins, _) =>
                            tappedCluster = clusterPins,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final clusterFinder = find.semantics.byLabel('Show 2 pins');
        final pinFinder = find.semantics.byLabel('Pin');
        expect(clusterFinder, findsOne);
        expect(pinFinder, findsOne);

        tester.semantics.tap(pinFinder);
        expect(tappedPin?.pinId, 'solo');

        tester.semantics.tap(clusterFinder);
        expect(tappedCluster?.length, 2);
        semantics.dispose();
      },
    );
  });

  group('presignedUrlExpiresAt fast-path', () {
    test('parses SigV4, SigV2, mixed case, fragments, and invalid inputs', () {
      expect(
        presignedUrlExpiresAt(
          'https://cdn.example.com/a.jpg?X-Amz-Date=20261221T120000Z&X-Amz-Expires=3600&X-Amz-Signature=abc',
        ),
        DateTime.utc(2026, 12, 21, 13, 0, 0),
      );
      expect(
        presignedUrlExpiresAt(
          'https://cdn.example.com/a.jpg?x-amz-date=20261221T120000Z&x-amz-expires=60#frag',
        ),
        DateTime.utc(2026, 12, 21, 12, 1, 0),
      );
      expect(
        presignedUrlExpiresAt(
          'https://cdn.example.com/a.jpg?Expires=1700000000',
        ),
        DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true),
      );
      expect(presignedUrlExpiresAt('https://cdn.example.com/a.jpg'), isNull);
      expect(
        presignedUrlExpiresAt('https://cdn.example.com/a.jpg?foo=bar'),
        isNull,
      );
    });
  });
}
