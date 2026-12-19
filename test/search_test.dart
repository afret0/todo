import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/main.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/theme.dart';

TaskRow _task(String id, String title,
        {String? notes, int? completedAt, int createdAt = 0}) =>
    TaskRow(
      id: id,
      listId: 'default',
      title: title,
      notes: notes,
      important: false,
      completedAt: completedAt,
      sortKey: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
      deleted: false,
      originDevice: 'dev-a',
    );

StepRow _step(String id, String taskId, String title) => StepRow(
      id: id,
      taskId: taskId,
      title: title,
      sortKey: 0,
      createdAt: 0,
      updatedAt: 0,
      deleted: false,
      originDevice: 'dev-a',
    );

void main() {
  group('searchTasks 过滤语义', () {
    final tasks = [
      _task('t1', '买牛奶', createdAt: 3),
      _task('t2', 'Äpfel kaufen', createdAt: 2),
      _task('t3', '周报', notes: '记得买牛奶和鸡蛋', createdAt: 1),
      _task('t4', '旧任务', completedAt: 5, createdAt: 0),
      _task('t5', '采购清单', createdAt: 4),
    ];
    final steps = [_step('s1', 't5', '牛奶布丁')];

    test('空与空白关键词返回全部含已完成', () {
      expect(TodoService.searchTasks(tasks, steps, ''), tasks);
      expect(TodoService.searchTasks(tasks, steps, '   '), tasks);
    });

    test('标题子串忽略大小写且支持非 ASCII', () {
      expect(TodoService.searchTasks(tasks, steps, 'äpfel').map((t) => t.id),
          ['t2']);
      expect(TodoService.searchTasks(tasks, steps, 'ÄPFEL').map((t) => t.id),
          ['t2']);
      expect(TodoService.searchTasks(tasks, steps, '牛奶').map((t) => t.id),
          ['t1', 't3', 't5']);
    });

    test('备注与步骤命中归到所属任务', () {
      expect(TodoService.searchTasks(tasks, steps, '鸡蛋').map((t) => t.id),
          ['t3']);
      expect(TodoService.searchTasks(tasks, steps, '布丁').map((t) => t.id),
          ['t5']);
    });

    test('已完成任务参与匹配且结果保持输入序', () {
      expect(TodoService.searchTasks(tasks, steps, '旧任务').map((t) => t.id),
          ['t4']);
      expect(TodoService.searchTasks(tasks, steps, '买').map((t) => t.id),
          ['t1', 't3']);
    });

    test('关键词首尾空白剔除，无命中返回空', () {
      expect(TodoService.searchTasks(tasks, steps, '  牛奶  ').map((t) => t.id),
          ['t1', 't3', 't5']);
      expect(TodoService.searchTasks(tasks, steps, '不存在'), isEmpty);
    });
  });

  testWidgets('顶栏搜索按钮全局搜索: 跨清单含已完成带清单名, 实时刷新, 禁拖动',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    late String workListId;
    late String weeklyTaskId;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      workListId = await service.addList('工作');
      await service.addTask(
          listId: TodoService.defaultListId, title: '买牛奶');
      weeklyTaskId = await service.addTask(listId: workListId, title: '写周报');
      final oldId =
          await service.addTask(listId: TodoService.defaultListId, title: '牛奶旧券');
      final oldRow = await (db.select(db.task)
            ..where((t) => t.id.equals(oldId)))
          .getSingle();
      await service.toggleComplete(oldRow);
      final purchaseId =
          await service.addTask(listId: workListId, title: '采购');
      await service.addStep(purchaseId, '牛奶布丁');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(tester.getTopLeft(find.text('搜索任务、步骤、备注')).dx,
        TLayout.sidebarWidth + 1);
    expect(find.text('买牛奶'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    expect(find.text('牛奶旧券'), findsOneWidget);
    expect(find.text('采购'), findsOneWidget);
    expect(find.textContaining('已完成 ('), findsNothing);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));

    await tester.enterText(find.byType(TextField), '牛奶');
    await tester.pump();
    expect(find.text('买牛奶'), findsOneWidget);
    expect(find.text('牛奶旧券'), findsOneWidget);
    expect(find.text('采购'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);
    final purchaseRow = find
        .ancestor(of: find.text('采购'), matching: find.byType(InkWell))
        .first;
    expect(
        find.descendant(of: purchaseRow, matching: find.text('工作')),
        findsOneWidget);

    final weeklyRow = await (db.select(db.task)
          ..where((t) => t.id.equals(weeklyTaskId)))
        .getSingle();
    await service.setTitle(weeklyRow, '牛奶周报');
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump();
    expect(find.text('牛奶周报'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.text('添加任务'), findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('macOS 新启动不点击 ⌘F 聚焦搜索, Esc 退出后 ⌘F 仍可用',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
          listId: TodoService.defaultListId, title: '苹果');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    Future<void> pressCmdF() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    await pressCmdF();
    var field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), '苹果');
    await tester.pump();
    expect(
        find.ancestor(of: find.text('苹果'), matching: find.byType(InkWell)),
        findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byIcon(Icons.search), findsOneWidget);

    await pressCmdF();
    field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('窄视口搜索框不位移, 仍从左侧起', (tester) async {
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

    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(tester.getTopLeft(find.text('搜索任务、步骤、备注')).dx,
        lessThan(TLayout.sidebarWidth));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });
}
