import 'package:flutter/material.dart';

class TSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

class TRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
}

class TLayout {
  static const double sidebarWidth = 264;
  static const double wideBreakpoint = 900;
  static const double rowMinHeight = 56;
  static const double formWidth = 480;
}

class TMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration base = Duration(milliseconds: 220);
  static const Curve curve = Curves.easeOutCubic;
}

const List<String> cjkFallback = [
  'PingFang SC',
  'Hiragino Sans GB',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
  'sans-serif',
];

ThemeData buildTodoTheme() {
  final scheme = ColorScheme.fromSeed(
      seedColor: Colors.teal, brightness: Brightness.dark);
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final text = base.textTheme
      .apply(fontFamilyFallback: cjkFallback)
      .copyWith(
        bodyMedium: base.textTheme.bodyMedium
            ?.copyWith(height: 1.7, fontFamilyFallback: cjkFallback),
        bodyLarge: base.textTheme.bodyLarge
            ?.copyWith(height: 1.7, fontFamilyFallback: cjkFallback),
      );
  return base.copyWith(
    textTheme: text,
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    filledButtonTheme: const FilledButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    textButtonTheme: const TextButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      margin: const EdgeInsets.symmetric(
          horizontal: TSpacing.lg, vertical: TSpacing.xs),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TRadius.md)),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TRadius.md)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(TRadius.sm)),
      isDense: true,
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TRadius.lg)),
    ),
  );
}
