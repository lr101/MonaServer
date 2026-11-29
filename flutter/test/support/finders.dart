import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Finds a tooltip by its message, like `find.byTooltip`.
///
/// `find.byTooltip` still recognizes only the framework's deprecated Material
/// `Tooltip` class. A `material_ui` [Tooltip] that excludes itself from
/// semantics exposes its message only on the widget, so it must be matched by
/// this library's type.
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
