import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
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
  testWidgets('同步与设置按钮固定在侧栏左下角', (tester) async {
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
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.byType(IconButton)),
        findsNWidgets(2));
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.byIcon(Icons.search)),
        findsOneWidget);
    final height = tester.getSize(find.byType(TodoApp)).height;
    final syncRect =
        tester.getRect(find.widgetWithIcon(IconButton, Icons.sync));
    final settingsRect = tester
        .getRect(find.widgetWithIcon(IconButton, Icons.settings_outlined));
    expect(syncRect.right, lessThanOrEqualTo(TLayout.sidebarWidth));
    expect(settingsRect.right, lessThanOrEqualTo(TLayout.sidebarWidth));
    expect(syncRect.left, lessThan(settingsRect.left));
    expect(syncRect.center.dy, settingsRect.center.dy);
    expect(height - syncRect.bottom, lessThanOrEqualTo(TSpacing.xxl));
    expect(height - settingsRect.bottom, lessThanOrEqualTo(TSpacing.xxl));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('未配置时同步按钮禁用', (tester) async {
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
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final button = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.sync));
    expect(button.onPressed, isNull);
    expect(find.text('我的一天'), findsWidgets);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('手动同步按钮触发同步并提示结果', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final backend = FakeBackend();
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
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .clearSnackBars();
    await tester.pump();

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

  testWidgets('首页添加框超长自动换行增高, 回车仍创建全文', (tester) async {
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

    final field = find.byType(TextField);
    final before = tester.getSize(field).height;
    const longText = '这是一段特别特别长的任务标题文字内容';
    await tester.enterText(field, longText * 8);
    await tester.pump();
    expect(tester.getSize(field).height, greaterThan(before * 2));

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    final tasks = await db.select(db.task).get();
    expect(tasks.singleWhere((t) => !t.deleted).title, longText * 8);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('缺省随机背景全区域透出且任务行扁平无卡', (tester) async {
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
    expect(appState.scope, AppState.bgScopeFull);
    expect(appState.sidebarOpaque, isFalse);
    expect(appState.paneOpaque(true), isFalse);
    expect(find.byType(ShellBackground), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    final row = find
        .ancestor(of: find.text('背景任务'), matching: find.byType(InkWell))
        .first;
    final sep = tester
        .widgetList<Container>(
            find.descendant(of: row, matching: find.byType(Container)))
        .firstWhere((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).border != null);
    expect((sep.decoration as BoxDecoration).border!.bottom.color,
        TColors.hairlineDark);
    expect(tester.widget<Text>(find.text('背景任务')).style!.color,
        TColors.inkStrongDark);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('任务标题超行截断, 行数设置即时生效且扁平行连续带发丝分隔', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    final longTitle = '超长任务标题' * 60;
    final secondTitle = '另一条超长任务' * 60;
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
          listId: TodoService.defaultListId, title: longTitle, myDay: true);
      await service.addTask(
          listId: TodoService.defaultListId, title: secondTitle, myDay: true);
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final titleFinder = find.text(longTitle);
    expect(titleFinder, findsOneWidget);
    final titleWidget = tester.widget<Text>(titleFinder);
    expect(titleWidget.maxLines, 5);
    expect(titleWidget.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(titleFinder).height, closeTo(5 * 24.0, 0.5));

    final row1 =
        find.ancestor(of: titleFinder, matching: find.byType(InkWell)).first;
    final row2 = find
        .ancestor(of: find.text(secondTitle), matching: find.byType(InkWell))
        .first;
    expect(tester.getRect(row2).top, tester.getRect(row1).bottom);
    for (final row in [row1, row2]) {
      final sep = tester
          .widgetList<Container>(
              find.descendant(of: row, matching: find.byType(Container)))
          .firstWhere((c) =>
              c.decoration is BoxDecoration &&
              (c.decoration as BoxDecoration).border != null);
      expect((sep.decoration as BoxDecoration).border!.bottom.width, 1);
    }
    expect(find.byType(Divider), findsNothing);

    await appState.setTaskTitleLines(2);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Text>(titleFinder).maxLines, 2);
    expect(tester.getSize(titleFinder).height, closeTo(2 * 24.0, 0.5));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('任务行无彩条无卡片, 已完成同样扁平', (tester) async {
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
          listId: TodoService.defaultListId, title: '甲', myDay: true);
      await service.addTask(
          listId: TodoService.defaultListId, title: '乙', myDay: true);
      final rows = await db.select(db.task).get();
      await service.toggleComplete(rows.firstWhere((r) => r.title == '乙'));
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    void expectFlat(String title) {
      final row = find
          .ancestor(of: find.text(title), matching: find.byType(InkWell))
          .first;
      expect(find.descendant(of: row, matching: find.byType(Positioned)),
          findsNothing);
      for (final box in tester.widgetList<DecoratedBox>(
          find.descendant(of: row, matching: find.byType(DecoratedBox)))) {
        final decoration = box.decoration;
        if (decoration is BoxDecoration) {
          expect(decoration.gradient, isNull);
        }
      }
    }

    expect(find.byType(Card), findsNothing);
    expectFlat('甲');
    await tester.tap(find.textContaining('已完成'));
    await tester.pump();
    await tester.pump();
    expectFlat('乙');

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('任务卡标题随任务字号独立缩放', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      await appState.setFontScale(125);
      await appState.setTaskFontScale(140);
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      await service.addTask(
          listId: TodoService.defaultListId, title: '甲', myDay: true);
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final base = buildTodoTheme().typography.englishLike.bodyMedium!.fontSize!;
    final title = tester.widget<Text>(find.text('甲'));
    expect(title.style!.fontSize, closeTo(base * 1.4, 0.01));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('重启恢复上次打开的视图', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    var controller = SyncController(store: store);
    var appState = AppState(store);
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

    await tester.tap(find.text('重要'));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(appState.view, 'important');

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    controller = SyncController(store: store);
    appState = AppState(store);
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('重要')),
        findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('选中清单被删后回落我的一天且重启不复活', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    var controller = SyncController(store: store);
    var appState = AppState(store);
    late TodoService service;
    late String listId;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      listId = await service.addList('工作');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    await tester.tap(find.text('工作'));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(appState.view, 'list');
    expect(appState.listId, listId);

    final rows = await (db.select(db.taskList)
          ..where((t) => t.id.equals(listId)))
        .get();
    await service.deleteList(rows.single);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(appState.view, AppState.openViewDefault);
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('我的一天')),
        findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    controller = SyncController(store: store);
    appState = AppState(store);
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(appState.view, AppState.openViewDefault);
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('我的一天')),
        findsOneWidget);

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });

  testWidgets('侧栏清单手柄拖动排序', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    late String workId;
    late String readId;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      workId = await service.addList('工作');
      readId = await service.addList('稍后读');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final readKey = ValueKey('list-$readId');
    final workKey = ValueKey('list-$workId');
    final handle = find.descendant(
        of: find.byKey(readKey), matching: find.byIcon(Icons.drag_handle));
    expect(handle, findsOneWidget);
    Opacity handleOpacity() => tester.widget<Opacity>(
        find.ancestor(of: handle, matching: find.byType(Opacity)).first);
    expect(handleOpacity().opacity, 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('稍后读')));
    await tester.pump();
    expect(handleOpacity().opacity, 1);

    final handleCenter = tester.getCenter(handle);
    final rowHeight = tester.getRect(find.byKey(readKey)).height;
    final drag = await tester.startGesture(handleCenter);
    await drag.moveTo(handleCenter - Offset(0, rowHeight * 0.75));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    late List<String> order;
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        order = (await service.watchLists().first).map((l) => l.id).toList();
        if (order.join(',') ==
            '${TodoService.defaultListId},$readId,$workId') {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(order, [TodoService.defaultListId, readId, workId]);
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(readKey)).dy,
        lessThan(tester.getTopLeft(find.byKey(workKey)).dy));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('侧栏清单手柄按住超过长按时限仍可拖动不弹菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    late String workId;
    late String readId;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      workId = await service.addList('工作');
      readId = await service.addList('稍后读');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final readKey = ValueKey('list-$readId');
    final handle = find.descendant(
        of: find.byKey(readKey), matching: find.byIcon(Icons.drag_handle));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('稍后读')));
    await tester.pump();

    final handleCenter = tester.getCenter(handle);
    final rowHeight = tester.getRect(find.byKey(readKey)).height;
    final drag = await tester.startGesture(handleCenter);
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(handleCenter - Offset(0, rowHeight * 0.75));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    late List<String> order;
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        order = (await service.watchLists().first).map((l) => l.id).toList();
        if (order.join(',') ==
            '${TodoService.defaultListId},$readId,$workId') {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(order, [TodoService.defaultListId, readId, workId]);
    expect(find.text('重命名'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('任务卡手柄按住后拖动排序', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    late String t1;
    late String t2;
    late String t3;
    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      t1 = await service.addTask(
          listId: TodoService.defaultListId, title: '任务一');
      t2 = await service.addTask(
          listId: TodoService.defaultListId, title: '任务二');
      t3 = await service.addTask(
          listId: TodoService.defaultListId, title: '任务三');
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('list-${TodoService.defaultListId}')));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final k3 = ValueKey('task-$t3');
    final handle = find.descendant(
        of: find.byKey(k3), matching: find.byIcon(Icons.drag_handle));
    expect(handle, findsOneWidget);
    final handleCenter = tester.getCenter(handle);
    final rowHeight = tester.getRect(find.byKey(k3)).height;
    final drag = await tester.startGesture(handleCenter);
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(handleCenter - Offset(0, rowHeight * 0.75));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    late List<String> order;
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        order = (await service
                .watchTasks('list', listId: TodoService.defaultListId)
                .first)
            .map((t) => t.id)
            .toList();
        if (order.join(',') == '$t1,$t3,$t2') {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(order, [t1, t3, t2]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('顶栏排序三档循环: 时间档禁拖动且已完成分组同序', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    final appState = AppState(store);
    late TodoService service;
    Future<void> setCreated(String id, int createdAt) async {
      final rec = (await store.record('task', id))!;
      await store.upsert(SyncRecord(
          table: 'task',
          id: id,
          deleted: false,
          updatedAt: rec.updatedAt + 1,
          deviceId: rec.deviceId,
          payload: {...rec.payload, 'createdAt': createdAt}));
    }

    await tester.runAsync(() async {
      await controller.init();
      await appState.init();
      service = TodoService(
          db: db,
          store: store,
          deviceId: controller.deviceId!,
          onChanged: controller.markLocalChanged);
      await service.seedDefaultList();
      await appState.setOpenLocation('list', TodoService.defaultListId);
      var i = 0;
      for (final title in ['甲', '乙', '丙', '丁']) {
        final id = await service.addTask(
            listId: TodoService.defaultListId, title: title);
        i++;
        await setCreated(id, i);
        if (title == '甲' || title == '乙') {
          await service.toggleComplete(
              await (db.select(db.task)..where((t) => t.id.equals(id)))
                  .getSingle());
        }
      }
    });
    await tester.pumpWidget(TodoApp(
        controller: controller, service: service, appState: appState));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    Future<void> settle() async {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    expect(find.byIcon(Icons.sort), findsOneWidget);
    expect(find.byType(ReorderableListView), findsOneWidget);

    await tester.tap(find.text('已完成 (2)'));
    await tester.pump();
    double dy(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(dy('丙'), lessThan(dy('丁')));
    expect(dy('甲'), lessThan(dy('乙')));

    await tester.tap(find.byIcon(Icons.sort));
    await settle();
    expect(find.byIcon(Icons.arrow_upward), findsNWidgets(2));
    expect(find.byType(ReorderableListView), findsNothing);
    expect(dy('丙'), lessThan(dy('丁')));
    expect(dy('甲'), lessThan(dy('乙')));

    await tester.tap(find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.arrow_upward)));
    await settle();
    expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    expect(dy('丁'), lessThan(dy('丙')));
    expect(dy('乙'), lessThan(dy('甲')));

    await tester.tap(find.byIcon(Icons.arrow_downward));
    await settle();
    expect(find.byIcon(Icons.sort), findsOneWidget);
    expect(find.byType(ReorderableListView), findsOneWidget);
    expect(dy('丙'), lessThan(dy('丁')));
    expect(dy('甲'), lessThan(dy('乙')));

    controller.dispose();
    appState.dispose();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => db.close());
  });
}
