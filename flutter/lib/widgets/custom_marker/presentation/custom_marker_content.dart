import 'dart:math' as math;
import 'dart:typed_data';

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/features/map_home/presentation/circle_with_indicator.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/map_marker_bitmaps.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

/// Grayscale filter applied to the group image of a pin marked gone.
const ColorFilter pinGoneColorFilter = ColorFilter.matrix([
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0, //
]);

String pinMarkerSemanticsLabel({
  required bool isGone,
  required MapPinDesign design,
}) {
  final designSuffix = design.style != 'classic'
      ? ' · ${design.name} pin design'
      : '';
  return isGone ? 'Pin marked gone$designSuffix' : 'Pin$designSuffix';
}

class PinMarkerImage extends StatelessWidget {
  const PinMarkerImage({
    super.key,
    required this.isGone,
    required this.image,
    this.style = 'classic',
    this.design,
  });

  final bool isGone;
  final Widget image;
  final String style;
  final MapPinDesign? design;

  @override
  Widget build(BuildContext context) {
    final resolvedDesign = design ?? MapPinDesign.forStyle(style);
    final pinImage = isGone
        ? ColorFiltered(colorFilter: pinGoneColorFilter, child: image)
        : image;
    return Semantics(
      label: pinMarkerSemanticsLabel(isGone: isGone, design: resolvedDesign),
      image: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : 48.0;
          final availableHeight = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : 56.0;
          final scale = math
              .min(availableWidth / 48, availableHeight / 56)
              .clamp(0.0, 1.0);
          final width = 48 * scale;
          final height = 56 * scale;
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final effectiveOutlineWidth = resolvedDesign.outlineWidth <= 0
              ? 2.0
              : math.max(resolvedDesign.outlineWidth, 2.0);
          final strokeWidth = math.max(effectiveOutlineWidth * scale, 2.0);
          final effectiveOutlineColor =
              resolvedDesign.outlineWidth <= 0 ||
                  (isDark &&
                      resolvedDesign.outlineColor.computeLuminance() < 0.35)
              ? Colors.white.withValues(alpha: 0.92)
              : resolvedDesign.outlineColor;
          final headDiameter = math.min(
            width * (resolvedDesign.shape == 'circle' ? .9 : .88),
            height * (resolvedDesign.shape == 'circle' ? .82 : .72),
          );
          final headCenterY = switch (resolvedDesign.shape) {
            'circle' => height - headDiameter / 2 - scale,
            'shield' => height * .36,
            _ => height * .34,
          };
          final overlayDiameter = headDiameter * .64;
          final overlayLeft = (width - overlayDiameter) / 2;
          final overlayTop = headCenterY - overlayDiameter / 2;
          // Keep round markers framed like the round group profile image.
          final markerImage = resolvedDesign.shape == 'circle'
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fromRect(
                      rect: mapPinCircleRect(
                        Size(width - strokeWidth, height - strokeWidth),
                      ).shift(Offset(strokeWidth / 2, strokeWidth / 2)),
                      child: ClipOval(child: pinImage),
                    ),
                  ],
                )
              : Transform.scale(
                  scale: resolvedDesign.imageZoom,
                  child: pinImage,
                );
          // Keep preview bounds from stretching the canvas beyond this geometry.
          return Align(
            widthFactor: 1,
            heightFactor: 1,
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      key: ValueKey('pin-style-frame-${resolvedDesign.style}'),
                      painter: _MapPinShadowPainter(
                        resolvedDesign,
                        strokeWidth: strokeWidth,
                      ),
                      foregroundPainter: _MapPinOutlinePainter(
                        resolvedDesign,
                        strokeWidth: strokeWidth,
                        outlineColor: effectiveOutlineColor,
                      ),
                      child: ClipPath(
                        clipper: _MapPinClipper(
                          resolvedDesign.shape,
                          strokeWidth: strokeWidth,
                        ),
                        child: markerImage,
                      ),
                    ),
                  ),
                  if (resolvedDesign.badge != 'none')
                    Positioned(
                      top: 3 * scale,
                      right: 1 * scale,
                      child: DecoratedBox(
                        key: ValueKey(
                          'pin-style-emblem-${resolvedDesign.style}',
                        ),
                        decoration: BoxDecoration(
                          color: resolvedDesign.outlineColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: resolvedDesign.bodyColor),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(2 * scale),
                          child: Icon(
                            switch (resolvedDesign.badge) {
                              'star' => Icons.star,
                              'sun' => Icons.wb_sunny,
                              'leaf' => Icons.eco,
                              _ => Icons.auto_awesome,
                            },
                            color: resolvedDesign.bodyColor,
                            size: 10 * scale,
                          ),
                        ),
                      ),
                    ),
                  if (isGone)
                    Positioned(
                      left: overlayLeft + overlayDiameter - 10 * scale,
                      top: overlayTop + overlayDiameter - 10 * scale,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(scale),
                          child: Icon(
                            Icons.remove_circle_outline,
                            color: Colors.white,
                            size: 11 * scale,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class CustomMarkerContent extends ConsumerStatefulWidget {
  static const double markerWidth = 36;
  static const double markerHeight = 42;
  static const double markerHitTargetWidth = 48;
  static const double markerHitTargetHeight = 56;

  final PinEntity pinDto;

  const CustomMarkerContent({super.key, required this.pinDto});

  @override
  ConsumerState<CustomMarkerContent> createState() =>
      _CustomMarkerContentState();
}

class _CustomMarkerContentState extends ConsumerState<CustomMarkerContent> {
  void _onBitmapReady() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pinDto = widget.pinDto;
    final group = ref.watch(groupMetadataProvider(pinDto.groupId)).value;
    final catalog = ref
        .watch(groupPinDesignCatalogProvider(pinDto.groupId))
        .value;
    final style = group?.pinStyle ?? 'classic';
    final design = MapPinDesign.forCatalog(catalog, style);
    final Uint8List imageBytes =
        ref.watch(groupProfilePictureSmallByIdProvider(pinDto.groupId)).value ??
        ref.read(defaultErrorImageProvider);
    // Dense maps repaint every visible marker on each pan/zoom frame, so draw
    // a cached bitmap once the group image is decoded.
    final bitmap = MapMarkerBitmaps.pin(
      imageBytes: imageBytes,
      design: design,
      isGone: pinDto.isGone,
      isDark: Theme.of(context).brightness == Brightness.dark,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      onReady: _onBitmapReady,
    );
    final Widget markerImage = bitmap == null
        ? PinMarkerImage(
            isGone: pinDto.isGone,
            style: style,
            design: design,
            image: Image.memory(
              imageBytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          )
        : Semantics(
            label: pinMarkerSemanticsLabel(
              isGone: pinDto.isGone,
              design: design,
            ),
            image: true,
            child: CustomPaint(
              key: ValueKey('pin-bitmap-${design.style}'),
              size: const Size(
                CustomMarkerContent.markerWidth,
                CustomMarkerContent.markerHeight,
              ),
              painter: MarkerBitmapPainter(
                bitmap,
                margin: MapMarkerBitmaps.pinMargin,
              ),
            ),
          );

    return SizedBox(
      width: CustomMarkerContent.markerHitTargetWidth,
      height: CustomMarkerContent.markerHitTargetHeight,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: CustomMarkerContent.markerWidth,
          height: CustomMarkerContent.markerHeight,
          child: markerImage,
        ),
      ),
    );
  }
}

class _MapPinShadowPainter extends CustomPainter {
  const _MapPinShadowPainter(this.design, {required this.strokeWidth});

  final MapPinDesign design;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 48;
    final pathSize = Size(size.width - strokeWidth, size.height - strokeWidth);
    final path = mapPinPath(
      pathSize,
      design.shape,
    ).shift(Offset(strokeWidth / 2, strokeWidth / 2));
    canvas.drawShadow(
      path,
      Colors.black.withValues(alpha: .3),
      3 * scale,
      true,
    );
  }

  @override
  bool shouldRepaint(_MapPinShadowPainter oldDelegate) =>
      oldDelegate.design != design || oldDelegate.strokeWidth != strokeWidth;
}

class _MapPinOutlinePainter extends CustomPainter {
  const _MapPinOutlinePainter(
    this.design, {
    required this.strokeWidth,
    required this.outlineColor,
  });

  final MapPinDesign design;
  final double strokeWidth;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (strokeWidth <= 0) return;
    final pathSize = Size(size.width - strokeWidth, size.height - strokeWidth);
    final path = mapPinPath(
      pathSize,
      design.shape,
    ).shift(Offset(strokeWidth / 2, strokeWidth / 2));
    canvas.drawPath(
      path,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_MapPinOutlinePainter oldDelegate) =>
      oldDelegate.design != design ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.outlineColor != outlineColor;
}

class _MapPinClipper extends CustomClipper<Path> {
  const _MapPinClipper(this.shape, {required this.strokeWidth});

  final String shape;
  final double strokeWidth;

  @override
  Path getClip(Size size) {
    final pathSize = Size(size.width - strokeWidth, size.height - strokeWidth);
    return mapPinPath(
      pathSize,
      shape,
    ).shift(Offset(strokeWidth / 2, strokeWidth / 2));
  }

  @override
  bool shouldReclip(_MapPinClipper oldClipper) =>
      oldClipper.shape != shape || oldClipper.strokeWidth != strokeWidth;
}

Path mapPinPath(Size size, String shape) {
  final width = size.width;
  final height = size.height;
  final center = width / 2;
  if (shape == 'shield') {
    return Path()
      ..moveTo(width * .17, height * .07)
      ..quadraticBezierTo(width * .08, height * .07, width * .08, height * .16)
      ..lineTo(width * .08, height * .38)
      ..quadraticBezierTo(width * .08, height * .55, center, height)
      ..quadraticBezierTo(width * .92, height * .55, width * .92, height * .38)
      ..lineTo(width * .92, height * .16)
      ..quadraticBezierTo(width * .92, height * .07, width * .83, height * .07)
      ..close();
  }

  if (shape == 'circle') {
    return Path()..addOval(mapPinCircleRect(size));
  }

  return Path()
    ..moveTo(center, height)
    ..cubicTo(
      center - width * .1,
      height * .72,
      width * .04,
      height * .54,
      width * .04,
      height * .34,
    )
    ..cubicTo(
      width * .04,
      height * .15,
      width * .24,
      height * .05,
      center,
      height * .05,
    )
    ..cubicTo(
      width * .76,
      height * .05,
      width * .96,
      height * .15,
      width * .96,
      height * .34,
    )
    ..cubicTo(
      width * .96,
      height * .54,
      center + width * .1,
      height * .72,
      center,
      height,
    )
    ..close();
}

Rect mapPinCircleRect(Size size) {
  final radius = math.min(size.width * .46, size.height * .42);
  final centerY = size.height - radius;
  return Rect.fromCircle(
    center: Offset(size.width / 2, centerY),
    radius: radius,
  );
}

class RankedClusterMarker extends ConsumerWidget {
  final List<GroupRankingDtoInner> ranking;
  final int totalMarkers;
  final String regionName;

  const RankedClusterMarker({
    super.key,
    required this.ranking,
    required this.totalMarkers,
    required this.regionName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final top3 = ranking.take(3).toList();

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        // --- 1. THE CARD CONTENT ---
        Container(
          width: 150,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.orange.withValues(alpha: 0.6)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 8,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Region Name Header
              Text(
                regionName.toUpperCase(),
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.w900,
                  fontSize: 10,
                  letterSpacing: 1.1,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const Divider(height: 8, color: Colors.grey, thickness: 0.5),

              // Ranking List
              if (top3.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(4.0),
                  child: Text(
                    "No Data",
                    style: TextStyle(color: Colors.white70, fontSize: 10),
                  ),
                )
              else
                ...top3.asMap().entries.map((entry) {
                  final index = entry.key;
                  final item = entry.value;
                  final group = item.groupInfoDto;

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        // Rank #
                        Text(
                          "${index + 1}.",
                          style: TextStyle(
                            color: index == 0 ? Colors.amber : Colors.white70,
                            fontWeight: FontWeight.bold,
                            fontSize: 10,
                          ),
                        ),
                        const SizedBox(width: 4),

                        // Group Image
                        if (group != null)
                          SizedBox(
                            width: 22,
                            height: 22,
                            child: SmallProfilePicture.group(
                              groupId: group.id,
                              radius: 8,
                              child: Container(color: Colors.grey[800]),
                            ),
                          ),
                        const SizedBox(width: 6),

                        // Name & Points
                        Expanded(
                          child: Text(
                            group?.name ?? "Unknown",
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          "${item.points ?? 0}",
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),

        // --- 2. THE TOTAL COUNT BADGE ---
        Positioned(
          top: -8,
          right: -8,
          child: CircleWithIndicator(
            color: Colors.orange,
            number: totalMarkers,
          ),
        ),
      ],
    );
  }
}
