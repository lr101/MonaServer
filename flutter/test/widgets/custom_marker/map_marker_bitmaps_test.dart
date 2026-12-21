import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:buff_lisa/features/map_home/presentation/circle_with_indicator.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker_content.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/map_marker_bitmaps.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _pixelRatio = 3.0;
const _pinSize = Size(
  CustomMarkerContent.markerWidth,
  CustomMarkerContent.markerHeight,
);

/// A non-square, high-contrast picture so fit, zoom and clipping mistakes
/// show up as pixel differences.
ui.Image _groupImage() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(60, 40);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xff1565c0));
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 30, 20),
    Paint()..color = const Color(0xffffc107),
  );
  canvas.drawCircle(
    const Offset(40, 28),
    9,
    Paint()..color = const Color(0xffe91e63),
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync(60, 40);
  picture.dispose();
  return image;
}

Future<Uint8List> _pixels(ui.Image image) async {
  final data = await image.toByteData();
  return data!.buffer.asUint8List();
}

/// Mean absolute channel difference (0–255) and share of pixels that differ
/// by more than a quarter of the range in any channel.
Future<(double, double)> _difference(ui.Image a, ui.Image b) async {
  expect(a.width, b.width);
  expect(a.height, b.height);
  final pa = await _pixels(a);
  final pb = await _pixels(b);
  var total = 0;
  var strong = 0;
  for (var i = 0; i < pa.length; i += 4) {
    var pixelMax = 0;
    for (var c = 0; c < 4; c++) {
      final d = (pa[i + c] - pb[i + c]).abs();
      total += d;
      if (d > pixelMax) pixelMax = d;
    }
    if (pixelMax > 64) strong++;
  }
  return (total / pa.length, strong / (pa.length / 4));
}

Future<ui.Image> _renderWidget(
  WidgetTester tester,
  Widget child,
  Size size,
) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox.fromSize(size: size, child: child),
        ),
      ),
    ),
  );
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(
    () => boundary.toImage(pixelRatio: _pixelRatio),
  ))!;
}

ui.Image _renderPainter(Size size, void Function(Canvas) paint) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(_pixelRatio);
  paint(canvas);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(
    (size.width * _pixelRatio).round(),
    (size.height * _pixelRatio).round(),
  );
  picture.dispose();
  return image;
}

void main() {
  final cases = <(String, MapPinDesign, bool)>[
    ('classic', MapPinDesign.forStyle('classic'), false),
    ('teardrop zoom', MapPinDesign.forStyle('moss'), false),
    ('gone', MapPinDesign.forStyle('moss'), true),
    ('circle', MapPinDesign.forStyle('sunset'), false),
    ('circle gone', MapPinDesign.forStyle('glacier'), true),
    ('shield', MapPinDesign.forStyle('aurora'), false),
    ('badge', MapPinDesign.forStyle('honey').copyWith(badge: 'star'), false),
    (
      'zoomed image',
      MapPinDesign.forStyle('copper').copyWith(imageZoom: 1.4),
      false,
    ),
  ];

  for (final (name, design, isGone) in cases) {
    for (final brightness in Brightness.values) {
      testWidgets('cached $name pin matches the widget (${brightness.name})', (
        tester,
      ) async {
        final groupImage = _groupImage();
        // Leave room for the shadow, like the bitmap margin.
        const margin = MapMarkerBitmaps.pinMargin;
        final canvasSize = Size(
          _pinSize.width + margin * 2,
          _pinSize.height + margin * 2,
        );
        final widgetImage = await _renderWidget(
          tester,
          Theme(
            data: ThemeData(brightness: brightness),
            child: Padding(
              padding: const EdgeInsets.all(margin),
              child: PinMarkerImage(
                isGone: isGone,
                style: design.style,
                design: design,
                image: RawImage(image: groupImage, fit: BoxFit.cover),
              ),
            ),
          ),
          canvasSize,
        );
        final bitmap = _renderPainter(canvasSize, (canvas) {
          canvas.translate(margin, margin);
          paintMapPin(
            canvas,
            _pinSize,
            design: design,
            image: groupImage,
            isGone: isGone,
            isDark: brightness == Brightness.dark,
          );
        });

        final (mean, strong) = (await tester.runAsync(
          () => _difference(widgetImage, bitmap),
        ))!;
        expect(mean, lessThan(1.5), reason: 'mean channel difference');
        expect(strong, lessThan(0.01), reason: 'share of differing pixels');
      });
    }
  }

  for (final count in [3, 46, 1234]) {
    testWidgets('cached cluster bubble $count matches the widget', (
      tester,
    ) async {
      const margin = MapMarkerBitmaps.bubbleMargin;
      const canvasSize = Size.square(clusterBubbleHitSize + margin * 2);
      late TextStyle textStyle;
      late Color primaryContainer;
      final widgetImage = await _renderWidget(
        tester,
        Builder(
          builder: (context) {
            textStyle = DefaultTextStyle.of(context).style
                .merge(clusterBubbleTextStyle);
            primaryContainer = Theme.of(context).colorScheme.primaryContainer;
            return CircleWithIndicator(color: Colors.orange, number: count);
          },
        ),
        canvasSize,
      );
      final bitmap = _renderPainter(canvasSize, (canvas) {
        canvas.translate(margin, margin);
        paintClusterBubble(
          canvas,
          count: count,
          primaryContainer: primaryContainer,
          textStyle: textStyle,
          textScaler: TextScaler.noScaling,
          textDirection: TextDirection.ltr,
        );
      });

      final (mean, strong) = (await tester.runAsync(
        () => _difference(widgetImage, bitmap),
      ))!;
      expect(mean, lessThan(1.5), reason: 'mean channel difference');
      expect(strong, lessThan(0.01), reason: 'share of differing pixels');
    });
  }

  testWidgets('cluster bubble keeps its label and tap target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 80,
            child: MapClusterBubble(count: 12, onTap: () => taps++),
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Show 12 pins'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byType(MapClusterBubble)));
    expect(taps, 1);
    expect(
      tester.getSize(find.byType(CustomPaint).last),
      const Size.square(clusterBubbleHitSize),
    );
  });

  testWidgets('bubble bitmaps are reused for equal inputs', (tester) async {
    MapMarkerBitmaps.clear();
    ui.Image bubble() => MapMarkerBitmaps.bubble(
      count: 7,
      primaryContainer: Colors.orange,
      textStyle: clusterBubbleTextStyle,
      textScaler: TextScaler.noScaling,
      textDirection: TextDirection.ltr,
      devicePixelRatio: 2,
    );
    expect(identical(bubble(), bubble()), isTrue);
  });

  for (final count in [3, 46, 1234]) {
    testWidgets('paintBubble matches paintClusterBubble for count $count', (
      tester,
    ) async {
      MapMarkerBitmaps.clear();
      const margin = MapMarkerBitmaps.bubbleMargin;
      const canvasSize = Size.square(clusterBubbleHitSize + margin * 2);
      const primaryContainer = Color(0xFFE88F1D);
      final expected = _renderPainter(canvasSize, (canvas) {
        canvas.translate(margin, margin);
        paintClusterBubble(
          canvas,
          count: count,
          primaryContainer: primaryContainer,
          textStyle: clusterBubbleTextStyle,
          textScaler: TextScaler.noScaling,
          textDirection: TextDirection.ltr,
        );
      });
      final actual = _renderPainter(canvasSize, (canvas) {
        MapMarkerBitmaps.paintBubble(
          canvas,
          center: Offset(
            margin + clusterBubbleHitSize / 2,
            margin + clusterBubbleHitSize / 2,
          ),
          count: count,
          primaryContainer: primaryContainer,
          textStyle: clusterBubbleTextStyle,
          textScaler: TextScaler.noScaling,
          textDirection: TextDirection.ltr,
          devicePixelRatio: _pixelRatio,
          bitmapPaint: Paint()..filterQuality = FilterQuality.low,
        );
      });

      final (mean, strong) = (await tester.runAsync(
        () => _difference(expected, actual),
      ))!;
      expect(mean, lessThan(1.5), reason: 'mean channel difference');
      expect(strong, lessThan(0.01), reason: 'share of differing pixels');
    });
  }
}
