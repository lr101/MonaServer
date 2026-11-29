import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/widgets/custom_feed/data/feed_description.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class FeedDescriptionExpandable extends ConsumerWidget {
  const FeedDescriptionExpandable({super.key, required this.pin});

  final PinEntity pin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final showLessOrMoreStyle = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.bold,
      color: theme.colorScheme.onSurfaceVariant,
    );
    final isExpanded = ref.watch(feedDescriptionProvider(pin.entryId));
    final toggleExpansion = ref.watch(
      feedDescriptionProvider(pin.entryId).notifier,
    );
    final text = pin.description ?? "";

    return LayoutBuilder(
      builder: (context, constraints) {
        final defaultStyle = DefaultTextStyle.of(context).style;

        final textPainterExpanded = getTextPainter(
          text,
          defaultStyle,
          null,
          constraints.maxWidth,
          textScaler: MediaQuery.textScalerOf(context),
          direction: Directionality.of(context),
        );

        final numLines = textPainterExpanded.computeLineMetrics().length;

        // If text is short, just show it
        if (numLines <= 2) {
          return Text(text, style: defaultStyle);
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The Description Text
            GestureDetector(
              onTap: () => toggleExpansion.toggle(),
              child: Text(
                text,
                maxLines: isExpanded ? null : 2,
                overflow: isExpanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: defaultStyle,
              ),
            ),
            TextButton(
              onPressed: toggleExpansion.toggle,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
              ),
              child: Text(
                isExpanded ? 'Show less' : 'Read more',
                style: showLessOrMoreStyle,
              ),
            ),
          ],
        );
      },
    );
  }

  TextPainter getTextPainter(
    String text,
    TextStyle style,
    int? numLines,
    double maxWidth, {
    TextScaler textScaler = TextScaler.noScaling,
    TextDirection direction = TextDirection.ltr,
  }) {
    return TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: numLines,
      textDirection: direction,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
  }
}
