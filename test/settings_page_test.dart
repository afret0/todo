import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/settings_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/memory_store.dart';

void main() {
  late MemorySyncStore store;
  late SyncController controller;
  late AppState appState;

  setUp(() async {
    store = MemorySyncStore();
    controller = SyncController(store: store);
    appState = AppState(store);
    await controller.init();
    await appState.init();
  });

  Future<void> cleanup(WidgetTester tester) async {
    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTodoTheme(),
      home: SettingsPage(controller: controller, appState: appState),
    ));
    await tester.pump();
  }

  testWidgets('WebDAV 根目录保存自动补 /todo/ 并回显', (tester) async {
    await pumpSettings(tester);
    await tester.enterText(
        find.byType(TextField).at(0), 'https://dav.example.com');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(controller.config!.webdavUrl, 'https://dav.example.com/todo/');
    expect(find.text('https://dav.example.com/todo/'), findsOneWidget);
    await cleanup(tester);
  });

  testWidgets('S3 空前缀保存回退 todo/', (tester) async {
    await pumpSettings(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('S3 兼容（OSS/MinIO/R2）').last);
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://oss.example.com');
    await tester.enterText(fields.at(1), 'bucket');
    await tester.enterText(fields.at(2), 'region');
    await tester.enterText(fields.at(5), '');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(controller.config!.s3Prefix, 'todo/');
    await cleanup(tester);
  });

  testWidgets('远端丢失保护缺省开, 关闭保存落库', (tester) async {
    await pumpSettings(tester);
    final tile = find.widgetWithText(SwitchListTile, '远端丢失保护');
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pump();
    await tester.enterText(
        find.byType(TextField).at(0), 'https://dav.example.com');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(controller.config!.lossProtect, isFalse);
    await cleanup(tester);
  });

  testWidgets('密码眼睛切换明文', (tester) async {
    await pumpSettings(tester);
    TextField passField =
        tester.widget<TextField>(find.byType(TextField).at(2));
    expect(passField.obscureText, isTrue);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();
    passField = tester.widget<TextField>(find.byType(TextField).at(2));
    expect(passField.obscureText, isFalse);
    await cleanup(tester);
  });

  testWidgets('字体选择落库', (tester) async {
    await pumpSettings(tester);
    expect(find.text('字体'), findsOneWidget);
    expect(find.text('默认黑体'), findsOneWidget);
    await tester.tap(find.text('选择…').at(3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('楷体'));
    await tester.pumpAndSettle();
    expect(appState.fontFamily, 'kai');
    expect(store.metas[uiFontFamilySettingKey], 'kai');
    await cleanup(tester);
  });

  testWidgets('字号滑条松手才落库', (tester) async {
    await pumpSettings(tester);
    expect(find.text('字号'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.text('选择…').at(4));
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 100);
    expect(slider.max, AppState.fontScaleMax.toDouble());
    expect(find.byType(Slider), findsOneWidget);
    slider.onChanged!(120);
    await tester.pump();
    expect(store.metas[uiFontScaleSettingKey], isNull);
    slider.onChangeEnd!(120);
    await tester.pumpAndSettle();
    expect(appState.fontScale, 120);
    expect(store.metas[uiFontScaleSettingKey], '120');
    await cleanup(tester);
  });

  testWidgets('任务字号滑条落库且可回跟随全局', (tester) async {
    await pumpSettings(tester);
    expect(find.text('任务字号'), findsOneWidget);
    expect(find.text('跟随全局'), findsOneWidget);
    await tester.tap(find.text('选择…').at(5));
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 100);
    slider.onChangeEnd!(140);
    await tester.pumpAndSettle();
    expect(appState.taskFontScale, 140);
    expect(store.metas[uiTaskFontScaleSettingKey], '140');
    await tester.tap(find.text('跟随全局').last);
    await tester.pumpAndSettle();
    expect(appState.taskFontScale, isNull);
    expect(store.metas[uiTaskFontScaleSettingKey], '');
    await cleanup(tester);
  });

  testWidgets('标题行数选择落库', (tester) async {
    await pumpSettings(tester);
    expect(find.text('标题最多行数'), findsOneWidget);
    expect(find.text('5 行'), findsOneWidget);
    await tester.tap(find.text('选择…').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 行'));
    await tester.pumpAndSettle();
    expect(appState.taskTitleLines, 3);
    expect(store.metas[uiTaskTitleLinesSettingKey], '3');
    await cleanup(tester);
  });

  testWidgets('深色模式切换落库', (tester) async {
    await pumpSettings(tester);
    expect(appState.dark, isTrue);
    await tester.tap(find.widgetWithText(SwitchListTile, '深色模式'));
    await tester.pump();
    expect(appState.dark, isFalse);
    expect(store.metas[uiDarkSettingKey], '0');
    await cleanup(tester);
  });
}