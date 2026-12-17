import 'package:flutter_test/flutter_test.dart';
import 'package:nativeapi/nativeapi.dart' show Rectangle;
import 'package:todo/state/window_prefs.dart';

void main() {
  const primary = Rectangle(x: 0, y: 0, width: 1920, height: 1080);
  const secondary = Rectangle(x: 1920, y: 0, width: 2560, height: 1440);

  group('defaultBounds', () {
    test('大屏取 GaDou 同款 1300×900 居中', () {
      expect(WindowPrefs.defaultBounds(primary),
          const Rectangle(x: 310, y: 90, width: 1300, height: 900));
    });

    test('工作区小于默认取 90% 居中', () {
      const small = Rectangle(x: 100, y: 50, width: 1000, height: 700);
      expect(WindowPrefs.defaultBounds(small),
          const Rectangle(x: 150, y: 85, width: 900, height: 630));
    });

    test('只有高度不够时宽度仍取 1300', () {
      const shortScreen = Rectangle(x: 0, y: 0, width: 1600, height: 800);
      expect(WindowPrefs.defaultBounds(shortScreen),
          const Rectangle(x: 150, y: 40, width: 1300, height: 720));
    });
  });

  group('decodeBounds', () {
    test('roundtrip 保留小数坐标', () {
      const bounds = Rectangle(x: 12.5, y: -30.25, width: 1100, height: 700.5);
      expect(WindowPrefs.decodeBounds(WindowPrefs.encodeBounds(bounds)), bounds);
    });

    test('null/空串/坏 JSON/非对象/缺字段/字符串数字/非正尺寸/无穷 一律 null', () {
      const dirty = [
        '',
        'abc',
        '{bad json',
        '[1,2,3,4]',
        '{"x":0,"y":0,"width":100}',
        '{"x":"0","y":0,"width":100,"height":100}',
        '{"x":0,"y":0,"width":0,"height":100}',
        '{"x":0,"y":0,"width":100,"height":-5}',
        '{"x":0,"y":0,"width":1e999,"height":100}',
      ];
      for (final raw in dirty) {
        expect(WindowPrefs.decodeBounds(raw), isNull, reason: raw);
      }
      expect(WindowPrefs.decodeBounds(null), isNull);
    });
  });

  group('restoreBounds', () {
    const saved = Rectangle(x: 200, y: 100, width: 1100, height: 700);

    test('无已存回默认居中', () {
      expect(WindowPrefs.restoreBounds(null, [primary], primary),
          WindowPrefs.defaultBounds(primary));
    });

    test('在屏内原样恢复逐像素不改', () {
      expect(WindowPrefs.restoreBounds(saved, [primary], primary), saved);
    });

    test('部分出屏仍原样恢复', () {
      const partial = Rectangle(x: 1800, y: 900, width: 1100, height: 700);
      expect(WindowPrefs.restoreBounds(partial, [primary], primary), partial);
    });

    test('落在副屏内原样恢复', () {
      expect(
          WindowPrefs.restoreBounds(
              const Rectangle(x: 2100, y: 200, width: 1200, height: 800),
              [primary, secondary],
              primary),
          const Rectangle(x: 2100, y: 200, width: 1200, height: 800));
    });

    test('完全离屏回默认居中', () {
      const offscreen = Rectangle(x: 5000, y: 3000, width: 1100, height: 700);
      expect(WindowPrefs.restoreBounds(offscreen, [primary, secondary], primary),
          WindowPrefs.defaultBounds(primary));
    });
  });
}