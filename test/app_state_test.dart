import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/bg_theme.dart';
import 'package:todo/state/app_state.dart';

import 'helpers/memory_store.dart';

void main() {
  late MemorySyncStore store;
  late AppState app;

  setUp(() {
    store = MemorySyncStore();
    app = AppState(store);
  });

  tearDown(() => app.dispose());

  Future<AppState> fresh() async {
    final next = AppState(store);
    addTearDown(next.dispose);
    await next.init();
    return next;
  }

  test('缺省暗色且缺省随机背景落库全部区域全部形状', () async {
    await app.init();
    expect(app.dark, isTrue);
    expect(app.themeId, shellBgRandom);
    expect(app.theme, isNotNull);
    expect(app.scope, AppState.bgScopeFull);
    expect(app.shapes, shellBgAllShapeIds.toSet());
    expect(app.bgActive, isTrue);
    expect(store.metas[bgThemeSettingKey], shellBgRandom);
    expect(store.metas[bgRandomSettingKey], encodeShellBgTheme(app.theme!));
  });

  test('缺省随机每次启动重随', () async {
    await app.init();
    final first = encodeShellBgTheme(app.theme!);
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(encodeShellBgTheme(next.theme!), isNot(first));
  });

  test('明暗切换落库且重启保留', () async {
    await app.init();
    await app.setDark(false);
    expect(app.dark, isFalse);
    expect(store.metas[uiDarkSettingKey], '0');
    expect((await fresh()).dark, isFalse);
    await app.setDark(true);
    expect((await fresh()).dark, isTrue);
  });

  test('非法明暗存量回退默认暗色', () async {
    store.metas[uiDarkSettingKey] = 'bogus';
    await app.init();
    expect(app.dark, isTrue);
  });

  test('固定主题与不使用重启保留且不重随', () async {
    await app.init();
    await app.setTheme(shellBgIndigo);
    final fixed = await fresh();
    expect(fixed.themeId, shellBgIndigo);
    expect(fixed.randomTheme, isNull);
    await fixed.setTheme(shellBgNone);
    final none = await fresh();
    expect(none.themeId, shellBgNone);
    expect(none.bgActive, isFalse);
    expect(none.sidebarOpaque, isTrue);
  });

  test('未知主题不写入且非法存量回退默认随机', () async {
    await app.init();
    await app.setTheme('bogus');
    expect(app.themeId, shellBgRandom);
    store.metas[bgThemeSettingKey] = 'bogus';
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(next.theme, isNotNull);
  });

  test('随机生成落库且重启重随', () async {
    await app.init();
    await app.randomize(rng: Random(7));
    expect(store.metas[bgRandomSettingKey], encodeShellBgTheme(app.theme!));
    final next = await fresh();
    expect(encodeShellBgTheme(next.theme!),
        isNot(encodeShellBgTheme(app.theme!)));
  });

  test('随机连刷替换旧结果且切走固定后可切回', () async {
    await app.init();
    await app.randomize(rng: Random(7));
    final first = encodeShellBgTheme(app.theme!);
    await app.randomize(rng: Random(8));
    final second = encodeShellBgTheme(app.theme!);
    expect(second, isNot(first));
    await app.setTheme(shellBgIndigo);
    await app.setTheme(shellBgRandom);
    expect(encodeShellBgTheme(app.theme!), second);
  });

  test('范围切换落库且非法存量回退默认', () async {
    await app.init();
    await app.setScope(AppState.bgScopeEmpty);
    expect(store.metas[bgScopeSettingKey], AppState.bgScopeEmpty);
    expect((await fresh()).scope, AppState.bgScopeEmpty);
    await app.setScope('bogus');
    expect(app.scope, AppState.bgScopeEmpty);
    store.metas[bgScopeSettingKey] = 'bogus';
    expect((await fresh()).scope, AppState.bgScopeFull);
  });

  test('存量栏间间隙并入全部区域', () async {
    store.metas[bgScopeSettingKey] = 'pane';
    await app.init();
    expect(app.scope, AppState.bgScopeFull);
    expect(app.sidebarOpaque, isFalse);
    expect(app.paneOpaque(true), isFalse);
  });

  test('形状勾选落库全不选为素纸底且重启保留', () async {
    await app.init();
    await app.setShapes({'blob', 'tri'});
    expect(store.metas[bgShapesSettingKey], 'blob,tri');
    expect((await fresh()).shapes, {'blob', 'tri'});
    await app.setShapes(<String>{});
    expect(store.metas[bgShapesSettingKey], '');
    final next = await fresh();
    expect(next.shapes, isEmpty);
    expect(next.bgActive, isTrue);
  });

  test('非法形状存量回退全部且未知标识被过滤', () async {
    await app.init();
    store.metas[bgShapesSettingKey] = 'bogus,tri';
    expect((await fresh()).shapes, shellBgAllShapeIds.toSet());
    await app.setShapes({'blob', 'bogus'});
    expect(app.shapes, {'blob'});
    expect(store.metas[bgShapesSettingKey], 'blob');
  });

  test('透出判定随范围变化', () async {
    await app.init();
    expect(app.sidebarOpaque, isFalse);
    expect(app.paneOpaque(true), isFalse);
    expect(app.paneOpaque(false), isFalse);

    await app.setScope(AppState.bgScopeEmpty);
    expect(app.sidebarOpaque, isTrue);
    expect(app.paneOpaque(true), isTrue);
    expect(app.paneOpaque(false), isFalse);
  });

  test('打开位置缺省我的一天且切换落库重启保留', () async {
    await app.init();
    expect(app.view, AppState.openViewDefault);
    expect(app.listId, isNull);
    await app.setOpenLocation('important', null);
    expect(store.metas[uiViewSettingKey], 'important');
    final smart = await fresh();
    expect(smart.view, 'important');
    expect(smart.listId, isNull);
    await smart.setOpenLocation('list', 'l1');
    expect(store.metas[uiViewSettingKey], 'list');
    expect(store.metas[uiListIdSettingKey], 'l1');
    final list = await fresh();
    expect(list.view, 'list');
    expect(list.listId, 'l1');
    await list.setOpenLocation('all', 'l1');
    expect(store.metas[uiListIdSettingKey], '');
    final all = await fresh();
    expect(all.view, 'all');
    expect(all.listId, isNull);
  });

  test('打开位置非法存量回退默认且未知不写入', () async {
    store.metas[uiViewSettingKey] = 'bogus';
    await app.init();
    expect(app.view, AppState.openViewDefault);
    store.metas[uiViewSettingKey] = 'list';
    store.metas[uiListIdSettingKey] = '';
    final missingId = await fresh();
    expect(missingId.view, AppState.openViewDefault);
    await app.setOpenLocation('bogus', null);
    expect(app.view, AppState.openViewDefault);
    await app.setOpenLocation('list', null);
    expect(app.view, AppState.openViewDefault);
  });

  test('打开位置重置清键重启回默认', () async {
    await app.init();
    await app.setOpenLocation('list', 'l1');
    await app.resetOpenLocation();
    expect(app.view, AppState.openViewDefault);
    expect(app.listId, isNull);
    expect(store.metas[uiViewSettingKey], '');
    expect(store.metas[uiListIdSettingKey], '');
    final next = await fresh();
    expect(next.view, AppState.openViewDefault);
    expect(next.listId, isNull);
  });

  test('任务排序缺省手动, 三档循环落库重启保留', () async {
    await app.init();
    expect(app.taskSort, AppState.taskSortManual);
    await app.cycleTaskSort();
    expect(app.taskSort, AppState.taskSortCreatedAsc);
    expect(store.metas[uiTaskSortSettingKey], AppState.taskSortCreatedAsc);
    expect((await fresh()).taskSort, AppState.taskSortCreatedAsc);
    await app.cycleTaskSort();
    expect(app.taskSort, AppState.taskSortCreatedDesc);
    expect((await fresh()).taskSort, AppState.taskSortCreatedDesc);
    await app.cycleTaskSort();
    expect(app.taskSort, AppState.taskSortManual);
    expect(store.metas[uiTaskSortSettingKey], AppState.taskSortManual);
    expect((await fresh()).taskSort, AppState.taskSortManual);
  });

  test('任务排序非法存量回退手动', () async {
    store.metas[uiTaskSortSettingKey] = 'bogus';
    await app.init();
    expect(app.taskSort, AppState.taskSortManual);
  });

  test('标题行数缺省5, 设置落库重启保留', () async {
    await app.init();
    expect(app.taskTitleLines, AppState.taskTitleLinesDefault);
    await app.setTaskTitleLines(3);
    expect(store.metas[uiTaskTitleLinesSettingKey], '3');
    expect((await fresh()).taskTitleLines, 3);
    await app.setTaskTitleLines(1);
    expect((await fresh()).taskTitleLines, 1);
    await app.setTaskTitleLines(10);
    expect((await fresh()).taskTitleLines, 10);
  });

  test('标题行数越界不写入且非法存量回退默认', () async {
    await app.init();
    await app.setTaskTitleLines(0);
    await app.setTaskTitleLines(11);
    expect(app.taskTitleLines, AppState.taskTitleLinesDefault);
    expect(store.metas[uiTaskTitleLinesSettingKey], isNull);
    store.metas[uiTaskTitleLinesSettingKey] = 'bogus';
    expect((await fresh()).taskTitleLines, AppState.taskTitleLinesDefault);
    store.metas[uiTaskTitleLinesSettingKey] = '11';
    expect((await fresh()).taskTitleLines, AppState.taskTitleLinesDefault);
  });

  test('字体缺省默认黑体, 切换落库重启保留', () async {
    await app.init();
    expect(app.fontFamily, AppState.fontFamilyDefault);
    await app.setFontFamily('kai');
    expect(store.metas[uiFontFamilySettingKey], 'kai');
    expect((await fresh()).fontFamily, 'kai');
    await app.setFontFamily('serif');
    expect((await fresh()).fontFamily, 'serif');
  });

  test('未知字体不写入且非法存量回退默认', () async {
    await app.init();
    await app.setFontFamily('comic');
    expect(app.fontFamily, AppState.fontFamilyDefault);
    expect(store.metas[uiFontFamilySettingKey], isNull);
    store.metas[uiFontFamilySettingKey] = 'bogus';
    expect((await fresh()).fontFamily, AppState.fontFamilyDefault);
  });

  test('字号缺省100, 设置落库重启保留', () async {
    await app.init();
    expect(app.fontScale, AppState.fontScaleDefault);
    await app.setFontScale(85);
    expect(store.metas[uiFontScaleSettingKey], '85');
    expect((await fresh()).fontScale, 85);
    await app.setFontScale(200);
    expect((await fresh()).fontScale, 200);
    await app.setFontScale(120);
    expect((await fresh()).fontScale, 120);
  });

  test('任务字号缺省跟随全局, 设置落库重启保留, 清除回跟随', () async {
    await app.init();
    expect(app.taskFontScale, isNull);
    expect(app.effectiveTaskFontScale, AppState.fontScaleDefault);
    await app.setFontScale(125);
    expect(app.effectiveTaskFontScale, 125);
    await app.setTaskFontScale(140);
    expect(store.metas[uiTaskFontScaleSettingKey], '140');
    final next = await fresh();
    expect(next.taskFontScale, 140);
    expect(next.effectiveTaskFontScale, 140);
    await app.setTaskFontScale(null);
    expect(store.metas[uiTaskFontScaleSettingKey], '');
    expect((await fresh()).taskFontScale, isNull);
  });

  test('任务字号越界或非步进不写入且非法存量回退跟随', () async {
    await app.init();
    await app.setTaskFontScale(80);
    await app.setTaskFontScale(205);
    await app.setTaskFontScale(101);
    expect(app.taskFontScale, isNull);
    expect(store.metas[uiTaskFontScaleSettingKey], isNull);
    store.metas[uiTaskFontScaleSettingKey] = 'bogus';
    expect((await fresh()).taskFontScale, isNull);
    store.metas[uiTaskFontScaleSettingKey] = '205';
    expect((await fresh()).taskFontScale, isNull);
  });

  test('字号越界或非步进不写入且非法存量回退默认', () async {
    await app.init();
    await app.setFontScale(80);
    await app.setFontScale(205);
    await app.setFontScale(101);
    expect(app.fontScale, AppState.fontScaleDefault);
    expect(store.metas[uiFontScaleSettingKey], isNull);
    store.metas[uiFontScaleSettingKey] = 'bogus';
    expect((await fresh()).fontScale, AppState.fontScaleDefault);
    store.metas[uiFontScaleSettingKey] = '141';
    expect((await fresh()).fontScale, AppState.fontScaleDefault);
    store.metas[uiFontScaleSettingKey] = '205';
    expect((await fresh()).fontScale, AppState.fontScaleDefault);
  });
}