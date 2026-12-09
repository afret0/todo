import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../data/bg_theme.dart';
import '../sync/store.dart';

const uiDarkSettingKey = 'uiDark';

class AppState extends ChangeNotifier {
  AppState(this.store);

  final SyncStore store;

  static const bgScopePane = 'pane';
  static const bgScopeFull = 'full';
  static const bgScopeEmpty = 'empty';
  static const bgScopeDefault = bgScopeFull;

  bool dark = true;
  String themeId = shellBgRandom;
  String scope = bgScopeDefault;
  Set<String> shapes = shellBgAllShapeIds.toSet();
  ShellBgTheme? randomTheme;

  Future<void> init() async {
    final savedDark = await store.meta(uiDarkSettingKey);
    if (savedDark == '0' || savedDark == '1') {
      dark = savedDark == '1';
    } else if (savedDark != null) {
      logInfo('skip, 明暗设置非法回退默认暗色, raw: $savedDark');
    }
    final savedTheme = await store.meta(bgThemeSettingKey);
    if (savedTheme != null &&
        (isKnownShellBgTheme(savedTheme) || savedTheme == shellBgRandom)) {
      themeId = savedTheme;
    } else if (savedTheme != null) {
      logInfo('skip, 背景主题设置非法回退默认, raw: $savedTheme, fallback: $themeId');
    }
    final savedScope = await store.meta(bgScopeSettingKey);
    if (savedScope == bgScopePane ||
        savedScope == bgScopeFull ||
        savedScope == bgScopeEmpty) {
      scope = savedScope!;
    } else if (savedScope != null) {
      logInfo('skip, 背景范围设置非法回退默认, raw: $savedScope, fallback: $scope');
    }
    final savedShapes = await store.meta(bgShapesSettingKey);
    if (savedShapes != null) {
      final sanitized = sanitizeShellBgShapes(savedShapes);
      if (sanitized == null) {
        logInfo('skip, 背景形状设置非法回退全部, raw: $savedShapes');
      } else {
        shapes = sanitized.isEmpty ? <String>{} : sanitized.split(',').toSet();
      }
    }
    if (themeId == shellBgRandom) {
      logInfo('hit, 启动重随随机背景, savedTheme: ${savedTheme ?? '(未设置)'}');
      await randomize();
    }
    logInfo(
        'done, 外观已加载, dark: $dark, theme: $themeId, scope: $scope, shapeCount: ${shapes.length}');
  }

  ShellBgTheme? get theme =>
      themeId == shellBgRandom ? randomTheme : shellBgThemeOf(themeId);

  bool get bgActive => theme != null;

  bool get sidebarOpaque => !bgActive || scope == bgScopeEmpty;

  bool paneOpaque(bool hasTasks) =>
      !bgActive || (scope == bgScopeEmpty && hasTasks);

  bool get cardOpaque => !bgActive || scope != bgScopeFull;

  Future<void> setDark(bool value) async {
    if (value == dark) {
      return;
    }
    logInfo('done, 明暗已切换, $dark -> $value');
    dark = value;
    await store.setMeta(uiDarkSettingKey, value ? '1' : '0');
    notifyListeners();
  }

  Future<void> randomize({Random? rng}) async {
    final next = randomShellBgTheme(rng ?? Random());
    logInfo(
        'done, 随机背景已生成, hue: ${next.hue}, sat: ${next.sat}, light: ${next.light}, seed: ${next.seed}');
    randomTheme = next;
    themeId = shellBgRandom;
    await store.setMeta(bgRandomSettingKey, encodeShellBgTheme(next));
    await store.setMeta(bgThemeSettingKey, shellBgRandom);
    notifyListeners();
  }

  Future<void> setTheme(String value) async {
    if (!isKnownShellBgTheme(value) &&
        !(value == shellBgRandom && randomTheme != null)) {
      logInfo('skip, 未知背景主题标识不写入, bgTheme: $value');
      return;
    }
    if (value == themeId) {
      return;
    }
    logInfo('done, 背景主题已切换, $themeId -> $value');
    themeId = value;
    await store.setMeta(bgThemeSettingKey, value);
    notifyListeners();
  }

  Future<void> setScope(String value) async {
    if (value != bgScopePane &&
        value != bgScopeFull &&
        value != bgScopeEmpty) {
      logInfo('skip, 未知背景范围标识不写入, bgScope: $value');
      return;
    }
    if (value == scope) {
      return;
    }
    logInfo('done, 背景范围已切换, $scope -> $value');
    scope = value;
    await store.setMeta(bgScopeSettingKey, value);
    notifyListeners();
  }

  Future<void> setShapes(Set<String> next) async {
    final cleaned = shellBgShapeKinds
        .where((k) => next.contains(k.id))
        .map((k) => k.id)
        .toSet();
    if (cleaned.length != next.length) {
      logInfo(
          'skip, 背景形状含未知标识已过滤, in: ${next.length}, kept: ${cleaned.length}');
    }
    if (cleaned.length == shapes.length && cleaned.containsAll(shapes)) {
      return;
    }
    logInfo('done, 背景形状已更新, ${shapes.length} -> ${cleaned.length}');
    shapes = cleaned;
    await store.setMeta(
        bgShapesSettingKey,
        shellBgShapeKinds
            .where((k) => cleaned.contains(k.id))
            .map((k) => k.id)
            .join(','));
    notifyListeners();
  }
}