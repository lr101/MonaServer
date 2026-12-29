import 'dart:math' as math;

import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class RemoteRoundImage extends ConsumerWidget {
  const RemoteRoundImage({
    super.key,
    required this.image,
    required this.radius,
    this.progressive = false,
    this.child,
  });
  final RemoteImageReference image;
  final double radius;
  final bool progressive;
  final Widget? child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = Image.memory(
      ref.watch(defaultErrorImageProvider),
      fit: BoxFit.cover,
    );
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final targetDimension = radius * 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : targetDimension;
        final maxHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : targetDimension;
        final dimension = math.min(
          targetDimension,
          math.min(maxWidth, maxHeight),
        );
        return SizedBox.square(
          dimension: dimension,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.grey.withValues(alpha: 0.4),
                ),
              ),
              ClipOval(
                child: RemoteImage(
                  image: image,
                  policy: progressive
                      ? RemoteImagePolicy.previewThenFull
                      : RemoteImagePolicy.thumbnail,
                  placeholder: fallback,
                  errorWidget: fallback,
                ),
              ),
              if (isDark)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.72,
                        ),
                        width: 1,
                      ),
                    ),
                  ),
                ),
              ?child,
            ],
          ),
        );
      },
    );
  }
}
