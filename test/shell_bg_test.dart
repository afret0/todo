import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/bg_theme.dart';
import 'package:todo/ui/shell_background.dart';
import 'package:todo/ui/theme.dart';

class _CountingCanvas implements Canvas {
  var circles = 0;
  var paths = 0;

  @override
  void drawCircle(Offset c, double radius, Paint paint) => circles++;

  @override
  void drawPath(Path path, Paint paint) => paths++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('主题目录收录六套且 id 唯一', () {
    expect(shellBgThemes.length, 6);
    expect(shellBgThemes.map((t) => t.id).toSet().length, 6);
    expect(shellBgThemeOf(shellBgNone), isNull);
    expect(shellBgThemeOf('bogus'), isNull);
    expect(isKnownShellBgTheme(shellBgNone), isTrue);
    expect(isKnownShellBgTheme('bogus'), isFalse);
  });

  test('同主题同明暗构图确定', () {
    for (final theme in shellBgThemes) {
      for (final dark in [true, false]) {
        final a = shellBgScene(theme, dark: dark);
        final b = shellBgScene(theme, dark: dark);
        expect(a.colors, b.colors);
        expect(a.blobs.map((e) => [e.cx, e.cy, e.r]),
            b.blobs.map((e) => [e.cx, e.cy, e.r]));
      }
    }
  });

  test('构图随种子变化且波浪恒贴底', () {
    final blobYs = <double>[];
    final ringYs = <double>[];
    final shapeYs = <double>[];
    for (var seed = 1; seed <= 40; seed++) {
      final theme = ShellBgTheme(
          id: shellBgRandom,
          name: '随机图案',
          hue: 200,
          sat: 0.45,
          light: 0.64,
          seed: seed);
      final scene = shellBgScene(theme, dark: true);
      blobYs.addAll(scene.blobs.map((e) => e.cy));
      ringYs.addAll(scene.rings.map((e) => e.cy));
      shapeYs.addAll(scene.shapes.map((e) => e.cy));
      for (final w in scene.waves) {
        expect(w.base, greaterThanOrEqualTo(0.90));
      }
    }
    expect(blobYs.any((y) => y < 0.5), isTrue);
    expect(blobYs.any((y) => y > 0.8), isTrue);
    expect(ringYs.any((y) => y > 0.42), isTrue);
    expect(shapeYs.any((y) => y < 0.18 || y > 0.68), isTrue);
  });

  test('任何主题明暗两版文字对比度均不低于 4.5', () {
    for (final theme in shellBgThemes) {
      for (final dark in [true, false]) {
        final ink = dark ? TColors.inkDark : TColors.inkLight;
        final muted = dark ? TColors.inkMutedDark : TColors.inkMutedLight;
        final scene = shellBgScene(theme, dark: dark);
        expect(scene.blobs, isNotEmpty);
        expect(scene.rings, isNotEmpty);
        expect(scene.dots, isNotEmpty);
        expect(scene.waves, isNotEmpty);
        expect(scene.shapes.length, greaterThanOrEqualTo(8));
        for (final color in scene.colors) {
          expect(contrastRatio(ink, color), greaterThanOrEqualTo(4.5),
              reason: '${theme.id} dark=$dark ink vs $color');
          expect(contrastRatio(muted, color), greaterThanOrEqualTo(4.5),
              reason: '${theme.id} dark=$dark muted vs $color');
        }
      }
    }
  });

  test('图案对纸色有可见色差', () {
    for (final theme in shellBgThemes) {
      for (final dark in [true, false]) {
        final paper = dark ? TColors.paperDark : TColors.paperLight;
        var maxDelta = 0.0;
        for (final color in shellBgScene(theme, dark: dark).colors) {
          maxDelta = [
            maxDelta,
            (color.r * 255 - paper.r * 255).abs(),
            (color.g * 255 - paper.g * 255).abs(),
            (color.b * 255 - paper.b * 255).abs(),
          ].reduce((a, b) => a > b ? a : b);
        }
        expect(maxDelta, greaterThanOrEqualTo(6),
            reason: '${theme.id} dark=$dark 与纸色几乎无差异');
      }
    }
  });

  test('随机主题编解码可逆且非法串拒收', () {
    for (final seed in [1, 7, 99]) {
      final theme = randomShellBgTheme(Random(seed));
      final decoded = decodeShellBgTheme(encodeShellBgTheme(theme))!;
      expect(decoded.hue, theme.hue);
      expect(decoded.sat, theme.sat);
      expect(decoded.light, theme.light);
      expect(decoded.seed, theme.seed);
    }
    expect(decodeShellBgTheme('bogus'), isNull);
    expect(decodeShellBgTheme('360,0.45,0.64,11'), isNull);
    expect(decodeShellBgTheme('200,0.9,0.64,11'), isNull);
    expect(decodeShellBgTheme('200,0.45,0.9,11'), isNull);
    expect(decodeShellBgTheme('200,0.45,0.64,-1'), isNull);
  });

  test('随机窄带任意色相明暗两版对比度均不低于 4.5', () {
    for (var hue = 0.0; hue < 360; hue += 5) {
      for (final sat in [bgRandomSatMin, bgRandomSatMax]) {
        for (final light in [bgRandomLightMin, bgRandomLightMax]) {
          final theme = ShellBgTheme(
              id: shellBgRandom,
              name: '随机图案',
              hue: hue,
              sat: sat,
              light: light,
              seed: 42);
          for (final dark in [true, false]) {
            final ink = dark ? TColors.inkDark : TColors.inkLight;
            final muted = dark ? TColors.inkMutedDark : TColors.inkMutedLight;
            for (final color in shellBgScene(theme, dark: dark).colors) {
              expect(contrastRatio(ink, color), greaterThanOrEqualTo(4.5),
                  reason: 'hue=$hue sat=$sat light=$light dark=$dark');
              expect(contrastRatio(muted, color), greaterThanOrEqualTo(4.5),
                  reason: 'hue=$hue sat=$sat light=$light dark=$dark');
            }
          }
        }
      }
    }
  });

  test('形状目录十二种且清洗保持目录序', () {
    expect(shellBgShapeKinds.length, 12);
    expect(sanitizeShellBgShapes(null), isNull);
    expect(sanitizeShellBgShapes(''), '');
    expect(sanitizeShellBgShapes('bogus,tri'), isNull);
    expect(sanitizeShellBgShapes('tri,tri'), isNull);
    expect(sanitizeShellBgShapes('tri,blob'), 'blob,tri');
  });

  test('未启用形状不绘制且启用项位置不变', () {
    final theme = shellBgThemeOf(shellBgLavender)!;
    final scene = shellBgScene(theme, dark: true);
    const size = Size(1000, 800);

    final all = _CountingCanvas();
    ShellBgPainter(theme: theme, dark: true).paint(all, size);
    expect(all.circles,
        scene.blobs.length + scene.rings.length + scene.dots.length);

    final off = _CountingCanvas();
    ShellBgPainter(theme: theme, dark: true, enabled: <String>{})
        .paint(off, size);
    expect(off.circles, 0);
    expect(off.paths, 0);

    final onlyRing = _CountingCanvas();
    ShellBgPainter(theme: theme, dark: true, enabled: {'ring'})
        .paint(onlyRing, size);
    expect(onlyRing.circles, scene.rings.length);
    expect(onlyRing.paths, 0);
  });

  test('形状开关变化触发重绘而顺序无关', () {
    final theme = shellBgThemeOf(shellBgLavender)!;
    final base = ShellBgPainter(theme: theme, dark: true, enabled: {'tri'});
    expect(
        base.shouldRepaint(
            ShellBgPainter(theme: theme, dark: true, enabled: {'tri'})),
        isFalse);
    expect(
        base.shouldRepaint(
            ShellBgPainter(theme: theme, dark: true, enabled: {'tri', 'hex'})),
        isTrue);
    final full = ShellBgPainter(
        theme: theme, dark: true, enabled: shellBgAllShapeIds.toSet());
    expect(
        full.shouldRepaint(ShellBgPainter(
            theme: theme,
            dark: true,
            enabled: shellBgAllShapeIds.reversed.toSet())),
        isFalse);
  });
}