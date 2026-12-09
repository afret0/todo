import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/main.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';
import 'package:todo/ui/shell_background.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/fake_backend.dart';

void main() {
  testWidgets('顶栏动作按钮距窗口右缘不小于 TSpacing.sm', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final gap = tester.getSize(find.byType(TodoApp)).width -
        tester
            .getRect(find.widgetWithIcon(IconButton, Icons.settings_outlined))
            .right;
    expect(gap, greaterThanOrEqualTo(TSpacing.sm));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('未配置时同步按钮禁用', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final button = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.sync));
    expect(button.onPressed, isNull);
    expect(find.text('我的一天'), findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('手动同步按钮触发同步并提示结果', (tester) async {
    final backend = FakeBackend();
    backend.objects[SyncLayout.segmentKey('dev-b', 1)] =
        SyncLayout.encodeSegment([
      const SyncRecord(
          table: 'task',
          id: 't1',
          deleted: false,
          updatedAt: 100,
          deviceId: 'dev-b',
          payload: {'listId': 'l1', 'title': 'x', 'createdAt': 1}),
    ]);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 1));
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(
        store: store, backendFactory: (_) => backend);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      await controller.saveConfig(const SyncConfig(
          backend: 'webdav', webdavUrl: 'https://dav.example.com/todo/'));
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.sync));
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && controller.syncing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    expect(controller.lastReport, isNotNull);
    expect(controller.lastReport!.pulled, 1);
    expect(find.textContaining('↓1'), findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('添加任务并勾选完成后进入已完成分组', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, '买牛奶');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('买牛奶'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.circle_outlined).first);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('已完成 (1)'), findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('缺省随机背景透出且卡片透明', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      await service.addTask(
          listId: TodoService.defaultListId, title: '背景任务', myDay: true);
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(appState.bgActive, isTrue);
    expect(appState.cardOpaque, isFalse);
    expect(find.byType(ShellBackground), findsOneWidget);
    final card = tester.widget<Card>(find.byType(Card).first);
    expect(card.color, Colors.transparent);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });
}