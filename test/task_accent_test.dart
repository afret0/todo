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

  test('相邻创建序色相按黄金角分散', () {
    for (var i = 0; i < 50; i++) {
      expect(hueGap(i, i + 1), greaterThanOrEqualTo(100));
    }
  });

  test('百个创建序不重色', () {
    final colors = {for (var i = 0; i < 100; i++) taskAccentColor(i, dark: true)};
    expect(colors.length, 100);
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
