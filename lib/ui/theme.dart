import 'package:flutter/foundation.dart';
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
  static const double taskThumbSize = 40;
  static const double taskAccentWidth = 3;
  static const double formWidth = 480;
}

class TMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration base = Duration(milliseconds: 220);
  static const Curve curve = Curves.easeOutCubic;
}

class TColors {
  static const paperDark = Color(0xFF111113);
  static const surfaceDark = Color(0xFF17171A);
  static const surfaceAltDark = Color(0xFF1E1E23);
  static const fieldDark = Color(0xFF1F1F25);
  static const inkDark = Color(0xFFD9D6CF);
  static const inkMutedDark = Color(0xFFABA8A2);
  static const hairlineDark = Color(0xFF26262C);
  static const strongDark = Color(0xFF34343B);
  static const accentDark = Color(0xFF5EC9BC);
  static const onAccentDark = Color(0xFF10201D);
  static const dangerDark = Color(0xFFF87171);
  static const taskCardDark = Color(0xFF0E0E11);
  static const inkStrongDark = Color(0xFFEFEDE6);

  static const paperLight = Color(0xFFF6F4F0);
  static const surfaceLight = Color(0xFFFDFCFA);
  static const surfaceAltLight = Color(0xFFEFECE6);
  static const fieldLight = Color(0xFFF6F3EE);
  static const inkLight = Color(0xFF1C1917);
  static const inkMutedLight = Color(0xFF57534E);
  static const hairlineLight = Color(0xFFE7E2D9);
  static const strongLight = Color(0xFFD9D2C4);
  static const accentLight = Color(0xFF2F7E74);
  static const onAccentLight = Color(0xFFFFFFFF);
  static const dangerLight = Color(0xFFDC2626);
}

double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) /
      (la > lb ? lb + 0.05 : la + 0.05);
}

Color readableOn(Color color, Color background, {double ratio = 4.5}) {
  if (contrastRatio(color, background) >= ratio) {
    return color;
  }
  final target = background.computeLuminance() < 0.5
      ? const Color(0xFFFFFFFF)
      : const Color(0xFF000000);
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 24; i++) {
    final mid = (lo + hi) / 2;
    if (contrastRatio(Color.lerp(color, target, mid)!, background) >= ratio) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return Color.lerp(color, target, hi)!;
}

const List<String> cjkFallback = [
  'PingFang SC',
  'Hiragino Sans GB',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
  'sans-serif',
];

class TFonts {
  static const system = 'system';
  static const serif = 'serif';
  static const kai = 'kai';
  static const presetIds = [system, serif, kai];

  static String label(String id) => switch (id) {
        serif => '宋体（衬线）',
        kai => '楷体',
        _ => '默认黑体',
      };

  static List<String> chainOf(String id) => switch (id) {
        serif => const [
            'Georgia',
            'Times New Roman',
            'Songti SC',
            'STSong',
            'SimSun',
            'Noto Serif CJK SC',
            'serif',
          ],
        kai => const [
            'Kaiti SC',
            'STKaiti',
            'KaiTi',
            'AR PL UKai CN',
            'Noto Serif CJK SC',
            ...cjkFallback,
          ],
        _ => cjkFallback,
      };
}

ThemeData buildTodoTheme(
    {bool dark = true,
    String fontFamily = TFonts.system,
    double fontScale = 1.0}) {
  final scheme = dark
      ? const ColorScheme(
          brightness: Brightness.dark,
          primary: TColors.accentDark,
          onPrimary: TColors.onAccentDark,
          primaryContainer: Color(0xFF1C3A36),
          onPrimaryContainer: Color(0xFF9FE2D8),
          secondary: TColors.accentDark,
          onSecondary: TColors.onAccentDark,
          secondaryContainer: Color(0xFF1C3A36),
          onSecondaryContainer: Color(0xFF9FE2D8),
          error: TColors.dangerDark,
          onError: TColors.onAccentDark,
          surface: TColors.paperDark,
          onSurface: TColors.inkDark,
          onSurfaceVariant: TColors.inkMutedDark,
          surfaceContainerLow: TColors.surfaceDark,
          surfaceContainer: TColors.surfaceAltDark,
          surfaceContainerHigh: TColors.surfaceAltDark,
          surfaceContainerHighest: TColors.fieldDark,
          outline: TColors.strongDark,
          outlineVariant: TColors.hairlineDark,
        )
      : const ColorScheme(
          brightness: Brightness.light,
          primary: TColors.accentLight,
          onPrimary: TColors.onAccentLight,
          primaryContainer: Color(0xFFDCEFEA),
          onPrimaryContainer: Color(0xFF1D4F47),
          secondary: TColors.accentLight,
          onSecondary: TColors.onAccentLight,
          secondaryContainer: Color(0xFFDCEFEA),
          onSecondaryContainer: Color(0xFF1D4F47),
          error: TColors.dangerLight,
          onError: TColors.onAccentLight,
          surface: TColors.paperLight,
          onSurface: TColors.inkLight,
          onSurfaceVariant: TColors.inkMutedLight,
          surfaceContainerLow: TColors.surfaceLight,
          surfaceContainer: TColors.surfaceAltLight,
          surfaceContainerHigh: TColors.surfaceAltLight,
          surfaceContainerHighest: TColors.fieldLight,
          outline: TColors.strongLight,
          outlineVariant: TColors.hairlineLight,
        );
  var typography = Typography.material2021(
      platform: defaultTargetPlatform, colorScheme: scheme);
  if (fontScale != 1.0) {
    typography = typography.copyWith(
      englishLike: typography.englishLike.apply(fontSizeFactor: fontScale),
      dense: typography.dense.apply(fontSizeFactor: fontScale),
      tall: typography.tall.apply(fontSizeFactor: fontScale),
    );
  }
  final base =
      ThemeData(colorScheme: scheme, useMaterial3: true, typography: typography);
  final chain = TFonts.chainOf(fontFamily);
  final customFamily = fontFamily == TFonts.serif || fontFamily == TFonts.kai;
  final applied = base.textTheme.apply(
    fontFamily: customFamily ? chain.first : null,
    fontFamilyFallback: chain,
  );
  final text = applied.copyWith(
    bodyMedium: applied.bodyMedium?.copyWith(height: 1.7),
    bodyLarge: applied.bodyLarge?.copyWith(height: 1.7),
  );
  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    filledButtonTheme: const FilledButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    textButtonTheme: const TextButtonThemeData(
      style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
    ),
    outlinedButtonTheme: const OutlinedButtonThemeData(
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
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surfaceContainerLow),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TRadius.lg)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(TRadius.sm)),
      isDense: true,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.surfaceContainerHighest,
      contentTextStyle: TextStyle(color: scheme.onSurface),
    ),
  );
}

ThemeData taskTextThemeOf(ThemeData theme,
    {required int appScale, required int taskScale}) {
  if (appScale == taskScale) {
    return theme;
  }
  return theme.copyWith(
      textTheme: theme.textTheme.apply(fontSizeFactor: taskScale / appScale));
}

const double taskAccentHueStep = 45;

Color taskAccentColor(int index, {required bool dark}) {
  final hue = (index * taskAccentHueStep) % 360;
  return HSVColor.fromAHSV(1, hue, 0.62, dark ? 0.72 : 0.55).toColor();
}

LinearGradient taskAccentGradient(int index, {required bool dark}) =>
    LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        taskAccentColor(index, dark: dark),
        taskAccentColor(index + 1, dark: dark),
      ],
    );