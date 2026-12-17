import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/ui/theme.dart';

void main() {
  double hueOf(Color c) => HSVColor.fromColor(c).hue;

  double hueGap(int a, int b) {
    final d = (hueOf(taskAccentColor(a, dark: true)) -
            hueOf(taskAccentColor(b, dark: true)))
        .abs();
    return d > 180 ? 360 - d : d;
  }

  test('相邻显示位色相恒差一个步长且永不撞色', () {
    expect(taskAccentHueStep, greaterThanOrEqualTo(30));
    for (var i = 0; i < 50; i++) {
      expect(hueGap(i, i + 1), closeTo(taskAccentHueStep, 1));
    }
  });

  test('渐变首尾相接成连续光谱且八步绕回原点', () {
    for (var i = 0; i < 20; i++) {
      final g = taskAccentGradient(i, dark: true);
      expect(g.colors.first, taskAccentColor(i, dark: true));
      expect(g.colors.last, taskAccentColor(i + 1, dark: true));
      expect(g.colors.last,
          taskAccentGradient(i + 1, dark: true).colors.first);
    }
    expect(taskAccentColor(8, dark: true), taskAccentColor(0, dark: true));
  });

  test('暗哑不抢视线且明暗两套取值不同', () {
    final dark = taskAccentColor(3, dark: true);
    final light = taskAccentColor(3, dark: false);
    expect(HSVColor.fromColor(dark).value, lessThanOrEqualTo(0.75));
    expect(HSVColor.fromColor(dark).saturation, lessThanOrEqualTo(0.7));
    expect(dark, isNot(light));
    expect(
      HSVColor.fromColor(dark).value,
      greaterThan(HSVColor.fromColor(light).value),
    );
  });
}
