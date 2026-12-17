import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/ui/theme.dart';

void main() {
  for (final dark in [true, false]) {
    final scheme = buildTodoTheme(dark: dark).colorScheme;
    final label = dark ? '暗色' : '亮色';

    test('$label 正文与次级文字对各级表面 ≥4.5', () {
      for (final surface in [
        scheme.surface,
        scheme.surfaceContainerLow,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ]) {
        expect(contrastRatio(scheme.onSurface, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$label onSurface vs $surface');
        expect(contrastRatio(scheme.onSurfaceVariant, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$label onSurfaceVariant vs $surface');
      }
    });

    test('$label 品牌色对底 ≥3 且按钮文字对品牌色 ≥4.5', () {
      expect(contrastRatio(scheme.primary, scheme.surface),
          greaterThanOrEqualTo(3.0));
      expect(contrastRatio(scheme.onPrimary, scheme.primary),
          greaterThanOrEqualTo(4.5));
    });

    test('$label 错误色对底 ≥3', () {
      expect(contrastRatio(scheme.error, scheme.surface),
          greaterThanOrEqualTo(3.0));
    });

    test('$label 进度条轨道色不等于填充色且对填充 ≥3', () {
      expect(scheme.secondaryContainer, isNot(scheme.primary));
      expect(contrastRatio(scheme.primary, scheme.secondaryContainer),
          greaterThanOrEqualTo(3.0));
      expect(contrastRatio(scheme.onSecondaryContainer, scheme.secondaryContainer),
          greaterThanOrEqualTo(4.5));
    });
  }

  test('暗色任务卡标题对卡底 ≥7 且卡底比背景更深', () {
    expect(
        contrastRatio(TColors.inkStrongDark, TColors.taskCardDark),
        greaterThanOrEqualTo(7.0));
    expect(contrastRatio(TColors.inkMutedDark, TColors.taskCardDark),
        greaterThanOrEqualTo(4.5));
    expect(TColors.taskCardDark.computeLuminance(),
        lessThan(TColors.paperDark.computeLuminance()));
  });

  test('亮色任务卡标题对卡底 ≥7', () {
    final scheme = buildTodoTheme(dark: false).colorScheme;
    expect(contrastRatio(scheme.onSurface, scheme.surfaceContainerLow),
        greaterThanOrEqualTo(7.0));
  });

  test('字号缩放按因子作用于几何字级', () {
    final base = buildTodoTheme().typography.englishLike;
    final scaled = buildTodoTheme(fontScale: 1.2).typography.englishLike;
    expect(scaled.bodyMedium!.fontSize,
        closeTo(base.bodyMedium!.fontSize! * 1.2, 0.01));
    expect(scaled.titleMedium!.fontSize,
        closeTo(base.titleMedium!.fontSize! * 1.2, 0.01));
    expect(buildTodoTheme(fontScale: 1.2).textTheme.bodyMedium!.height, 1.7);
  });

  testWidgets('字号缩放经 Theme.of 合并后生效', (tester) async {
    late ThemeData resolved;
    await tester.pumpWidget(MaterialApp(
      theme: buildTodoTheme(dark: false, fontScale: 1.2),
      home: Builder(builder: (context) {
        resolved = Theme.of(context);
        return const SizedBox.shrink();
      }),
    ));
    final baseSize =
        buildTodoTheme(dark: false).typography.englishLike.bodyMedium!.fontSize!;
    expect(resolved.textTheme.bodyMedium!.fontSize, closeTo(baseSize * 1.2, 0.01));
    expect(resolved.textTheme.bodyMedium!.height, 1.7);
  });

  test('字体预设切换族与回退链, 默认黑体不改既有族', () {
    final base = buildTodoTheme();
    final serif = buildTodoTheme(fontFamily: TFonts.serif);
    final kai = buildTodoTheme(fontFamily: TFonts.kai);
    expect(serif.textTheme.bodyMedium!.fontFamily, 'Georgia');
    expect(serif.textTheme.bodyMedium!.fontFamilyFallback,
        contains('Songti SC'));
    expect(kai.textTheme.bodyMedium!.fontFamily, 'Kaiti SC');
    expect(kai.textTheme.bodyMedium!.fontFamilyFallback,
        contains('PingFang SC'));
    expect(base.textTheme.bodyMedium!.fontFamily,
        buildTodoTheme(fontFamily: TFonts.system).textTheme.bodyMedium!.fontFamily);
  });

  test('readableOn 不达标时向黑白二分到达标', () {
    const bg = Color(0xFF111113);
    final fixed = readableOn(const Color(0xFF333333), bg);
    expect(contrastRatio(fixed, bg), greaterThanOrEqualTo(4.5));
    const already = Color(0xFFD9D6CF);
    expect(readableOn(already, bg), already);
  });
}