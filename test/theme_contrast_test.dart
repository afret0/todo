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

  test('readableOn 不达标时向黑白二分到达标', () {
    const bg = Color(0xFF111113);
    final fixed = readableOn(const Color(0xFF333333), bg);
    expect(contrastRatio(fixed, bg), greaterThanOrEqualTo(4.5));
    const already = Color(0xFFD9D6CF);
    expect(readableOn(already, bg), already);
  });
}