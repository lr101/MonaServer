import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// External: find.byTooltip matches only the framework's Tooltip, not the one from material_ui.
Finder findTooltip(Pattern message, {bool skipOffstage = true}) {
  bool matches(String text) =>
      message is RegExp ? message.hasMatch(text) : text == message;
  return find.byWidgetPredicate(
    (widget) {
      if (widget is Tooltip) {
        final text = widget.message ?? widget.richMessage?.toPlainText() ?? '';
        if ((widget.excludeFromSemantics ?? false) || text.isEmpty) {
          return matches(text);
        }
      }
      return widget is RawTooltip && matches(widget.semanticsTooltip ?? '');
    },
    description: 'tooltip "$message"',
    skipOffstage: skipOffstage,
  );
}
