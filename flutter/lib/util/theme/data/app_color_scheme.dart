import 'package:material_ui/material_ui.dart';

extension AppColorScheme on ColorScheme {
  Color get primaryOnSurface =>
      brightness == Brightness.light && primary == const Color(0xFFFFB77C)
      ? const Color(0xFF8A4B00)
      : primary;
}
