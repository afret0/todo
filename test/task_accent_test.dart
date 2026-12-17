import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/ui/theme.dart';

void main() {
  test('竖线颜色按 id 固定且跨次调用一致', () {
    expect(
      taskAccentColor('task-a', dark: true),
      taskAccentColor('task-a', dark: true),
    );
    expect(
      taskAccentColor('task-a', dark: false),
      taskAccentColor('task-a', dark: false),
    );
  });

  test('不同 id 取色分散且不超过 12 色相', () {
    final colors = {
      for (var i = 0; i < 200; i++) taskAccentColor('t-$i', dark: true),
    };
    expect(colors.length, greaterThan(6));
    expect(colors.length, lessThanOrEqualTo(12));
  });

  test('明暗两套取值不同且暗色更亮', () {
    final dark = taskAccentColor('task-a', dark: true);
    final light = taskAccentColor('task-a', dark: false);
    expect(dark, isNot(light));
    expect(
      HSVColor.fromColor(dark).value,
      greaterThan(HSVColor.fromColor(light).value),
    );
  });
}
