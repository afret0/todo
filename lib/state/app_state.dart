import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../data/bg_theme.dart';
import '../sync/store.dart';
import '../ui/theme.dart';

const uiDarkSettingKey = 'uiDark';
const uiViewSettingKey = 'uiView';
const uiListIdSettingKey = 'uiListId';
const uiTaskSortSettingKey = 'uiTaskSort';
const uiTaskTitleLinesSettingKey = 'uiTaskTitleLines';
const uiFontFamilySettingKey = 'uiFontFamily';
const uiFontScaleSettingKey = 'uiFontScale';
const uiTaskFontScaleSettingKey = 'uiTaskFontScale';

class AppState extends ChangeNotifier {
  AppState(this.store);

  final SyncStore store;

  static const bgScopeFull = 'full';
  static const bgScopeEmpty = 'empty';
  static const bgScopeDefault = bgScopeFull;

  static const openViewDefault = 'myDay';
  static const knownOpenViews = {'myDay', 'important', 'planned', 'all', 'list'};

  static const taskSortManual = 'manual';
  static const taskSortCreatedAsc = 'createdAsc';
  static const taskSortCreatedDesc = 'createdDesc';

  static const taskTitleLinesDefault = 5;
  static const taskTitleLinesMin = 1;
  static const taskTitleLinesMax = 10;

  static const fontFamilyDefault = TFonts.system;
  static const fontScaleDefault = 100;
  static const fontScaleMin = 85;
  static const fontScaleMax = 200;
  static const fontScaleStep = 5;

  String view = openViewDefault;
  String? listId;
  String taskSort = taskSortManual;
  int taskTitleLines = taskTitleLinesDefault;
  String fontFamily = fontFamilyDefault;
  int fontScale = fontScaleDefault;
  int? taskFontScale;

  int get effectiveTaskFontScale => taskFontScale ?? fontScale;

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
    if (savedScope == bgScopeFull || savedScope == bgScopeEmpty) {
      scope = savedScope!;
    } else if (savedScope == 'pane') {
      scope = bgScopeFull;
      logInfo('done, 背景范围栏间间隙已并入全部区域, pane -> $scope');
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
    final savedView = await store.meta(uiViewSettingKey);
    final savedListId = await store.meta(uiListIdSettingKey);
    if (savedView != null && savedView.isNotEmpty) {
      if (knownOpenViews.contains(savedView) &&
          (savedView != 'list' ||
              (savedListId != null && savedListId.isNotEmpty))) {
        view = savedView;
        listId = savedView == 'list' ? savedListId : null;
      } else {
        logInfo(
            'skip, 打开位置存量非法回退默认, view: $savedView, listId: ${savedListId ?? '(无)'}, fallback: $openViewDefault');
      }
    }
    final savedTaskSort = await store.meta(uiTaskSortSettingKey);
    if (savedTaskSort == taskSortCreatedAsc ||
        savedTaskSort == taskSortCreatedDesc) {
      taskSort = savedTaskSort!;
    } else if (savedTaskSort != null && savedTaskSort != taskSortManual) {
      logInfo('skip, 任务排序存量非法回退手动, raw: $savedTaskSort');
    }
    final savedTitleLines = await store.meta(uiTaskTitleLinesSettingKey);
    if (savedTitleLines != null) {
      final parsed = int.tryParse(savedTitleLines);
      if (parsed != null &&
          parsed >= taskTitleLinesMin &&
          parsed <= taskTitleLinesMax) {
        taskTitleLines = parsed;
      } else {
        logInfo(
            'skip, 标题行数存量非法回退默认, raw: $savedTitleLines, fallback: $taskTitleLines');
      }
    }
    final savedFontFamily = await store.meta(uiFontFamilySettingKey);
    if (TFonts.presetIds.contains(savedFontFamily)) {
      fontFamily = savedFontFamily!;
    } else if (savedFontFamily != null) {
      logInfo(
          'skip, 字体存量非法回退默认, raw: $savedFontFamily, fallback: $fontFamily');
    }
    final savedFontScale = await store.meta(uiFontScaleSettingKey);
    if (savedFontScale != null) {
      final parsed = int.tryParse(savedFontScale);
      if (parsed != null &&
          parsed >= fontScaleMin &&
          parsed <= fontScaleMax &&
          (parsed - fontScaleMin) % fontScaleStep == 0) {
        fontScale = parsed;
      } else {
        logInfo(
            'skip, 字号存量非法回退默认, raw: $savedFontScale, fallback: $fontScale');
      }
    }
    final savedTaskFontScale = await store.meta(uiTaskFontScaleSettingKey);
    if (savedTaskFontScale != null && savedTaskFontScale.isNotEmpty) {
      final parsed = int.tryParse(savedTaskFontScale);
      if (parsed != null &&
          parsed >= fontScaleMin &&
          parsed <= fontScaleMax &&
          (parsed - fontScaleMin) % fontScaleStep == 0) {
        taskFontScale = parsed;
      } else {
        logInfo(
            'skip, 任务字号存量非法回退跟随全局, raw: $savedTaskFontScale');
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

  Future<void> setOpenLocation(String nextView, String? nextListId) async {
    if (!knownOpenViews.contains(nextView) ||
        (nextView == 'list' && (nextListId == null || nextListId.isEmpty))) {
      logInfo(
          'skip, 未知打开位置不写入, view: $nextView, listId: ${nextListId ?? '(无)'}');
      return;
    }
    final normalizedListId = nextView == 'list' ? nextListId : null;
    if (nextView == view && normalizedListId == listId) {
      return;
    }
    logInfo(
        'done, 打开位置已更新, $view:${listId ?? '-'} -> $nextView:${normalizedListId ?? '-'}');
    view = nextView;
    listId = normalizedListId;
    await store.setMeta(uiViewSettingKey, view);
    await store.setMeta(uiListIdSettingKey, listId ?? '');
    notifyListeners();
  }

  Future<void> resetOpenLocation() async {
    if (view == openViewDefault && listId == null) {
      return;
    }
    logInfo('done, 打开位置已重置, $view:${listId ?? '-'} -> $openViewDefault');
    view = openViewDefault;
    listId = null;
    await store.setMeta(uiViewSettingKey, '');
    await store.setMeta(uiListIdSettingKey, '');
    notifyListeners();
  }

  Future<void> cycleTaskSort() async {
    final next = switch (taskSort) {
      taskSortManual => taskSortCreatedAsc,
      taskSortCreatedAsc => taskSortCreatedDesc,
      _ => taskSortManual,
    };
    logInfo('done, 任务排序已切换, $taskSort -> $next');
    taskSort = next;
    await store.setMeta(uiTaskSortSettingKey, next);
    notifyListeners();
  }

  Future<void> setTaskTitleLines(int value) async {
    if (value < taskTitleLinesMin || value > taskTitleLinesMax) {
      logInfo(
          'skip, 标题行数越界不写入, 判定: 需要 $taskTitleLinesMin<=lines<=$taskTitleLinesMax, lines: $value');
      return;
    }
    if (value == taskTitleLines) {
      return;
    }
    logInfo('done, 标题行数已更新, $taskTitleLines -> $value');
    taskTitleLines = value;
    await store.setMeta(uiTaskTitleLinesSettingKey, '$value');
    notifyListeners();
  }

  Future<void> setFontFamily(String value) async {
    if (!TFonts.presetIds.contains(value)) {
      logInfo('skip, 未知字体标识不写入, fontFamily: $value');
      return;
    }
    if (value == fontFamily) {
      return;
    }
    logInfo('done, 字体已切换, $fontFamily -> $value');
    fontFamily = value;
    await store.setMeta(uiFontFamilySettingKey, value);
    notifyListeners();
  }

  Future<void> setFontScale(int value) async {
    if (value < fontScaleMin ||
        value > fontScaleMax ||
        (value - fontScaleMin) % fontScaleStep != 0) {
      logInfo(
          'skip, 字号越界或非步进值不写入, 判定: 需要 $fontScaleMin<=scale<=$fontScaleMax 且为 $fontScaleStep 的步进, scale: $value');
      return;
    }
    if (value == fontScale) {
      return;
    }
    logInfo('done, 字号已更新, $fontScale -> $value');
    fontScale = value;
    await store.setMeta(uiFontScaleSettingKey, '$value');
    notifyListeners();
  }

  Future<void> setTaskFontScale(int? value) async {
    if (value != null &&
        (value < fontScaleMin ||
            value > fontScaleMax ||
            (value - fontScaleMin) % fontScaleStep != 0)) {
      logInfo(
          'skip, 任务字号越界或非步进值不写入, 判定: 需要 $fontScaleMin<=scale<=$fontScaleMax 且为 $fontScaleStep 的步进, scale: $value');
      return;
    }
    if (value == taskFontScale) {
      return;
    }
    logInfo('done, 任务字号已更新, ${taskFontScale ?? '跟随全局'} -> ${value ?? '跟随全局'}');
    taskFontScale = value;
    await store.setMeta(uiTaskFontScaleSettingKey, value == null ? '' : '$value');
    notifyListeners();
  }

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
    if (value != bgScopeFull && value != bgScopeEmpty) {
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