import 'package:material_ui/material_ui.dart';

const okColor = Color(0xFF2E8B46);
const warnColor = Color(0xFFC98A1B);
const faultColor = Color(0xFFC93030);

ThemeData buildTheme(Brightness b) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2F7D6B),
    brightness: b,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
    fontFamilyFallback: const ['Helvetica Neue', 'Segoe UI', 'Roboto'],
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: const DividerThemeData(space: 1, thickness: 1),
  );
}
