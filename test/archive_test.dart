import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/archived_lists_page.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/theme.dart';

void main() {
  group('清单归档', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late AppState appState;
    late TodoService service;
    late String listId;

    Future<void> initHarness(WidgetTester tester,
        {bool incomplete = false, bool archive = false}) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      db = AppDb(NativeDatabase.memory());
      store = DriftSyncStore(db);
      controller = SyncController(store: store);
      appState = AppState(store);
      await tester.runAsync(() async {
        await controller.init();
        await appState.init();
        service = TodoService(
            db: db,
            store: store,
            deviceId: controller.deviceId!,
            onChanged: controller.markLocalChanged);
        await service.seedDefaultList();
        listId = await service.addList('阿里云优化');
        final t1 = await service.addTask(listId: listId, title: '任务甲');
        final t2 = await service.addTask(listId: listId, title: '任务乙');
        final rows = await service.watchTasks('list', listId: listId).first;
        await service.toggleComplete(
            rows.firstWhere((r) => r.id == t1));
        if (!incomplete) {
          final rows2 =
              await service.watchTasks('list', listId: listId).first;
          await service.toggleComplete(
              rows2.firstWhere((r) => r.id == t2));
        }
        if (archive) {
          final list = await service.watchList(listId).first;
          await service.archiveList(list!);
        }
      });
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    Future<void> teardown(WidgetTester tester) async {
      controller.dispose();
      appState.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
    }

    void pumpHome(WidgetTester tester) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: HomePage(
            controller: controller, service: service, appState: appState),
      ));
    }

    testWidgets('长按菜单归档: 侧栏隐藏入口出现, 任务视图仍含其任务', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      expect(find.text('阿里云优化'), findsOneWidget);
      await tester.longPress(find.text('阿里云优化'));
      await tester.pumpAndSettle();
      expect(find.text('归档'), findsOneWidget);
      await tester.tap(find.text('归档'));
      await settle(tester);
      await settle(tester);

      expect(find.text('阿里云优化'), findsNothing);
      final entry = find.text('已归档');
      expect(entry, findsOneWidget);
      final archiveRect = tester.getRect(entry);
      expect(archiveRect.right, lessThanOrEqualTo(TLayout.sidebarWidth));
      expect(archiveRect.top,
          greaterThan(tester.getRect(find.text('新建清单')).bottom));
      expect(find.widgetWithIcon(IconButton, Icons.archive_outlined),
          findsNothing);

      await tester.tap(find.byIcon(Icons.home_outlined));
      await settle(tester);
      await tester.tap(find.textContaining('已完成'));
      await settle(tester);
      expect(find.text('任务甲'), findsOneWidget);
      expect(find.text('任务乙'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('未完成清单与默认清单菜单无归档', (tester) async {
      await initHarness(tester, incomplete: true);
      pumpHome(tester);
      await settle(tester);

      await tester.longPress(find.text('阿里云优化'));
      await tester.pumpAndSettle();
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('归档'), findsNothing);
      await tester.tapAt(const Offset(1390, 10));
      await tester.pumpAndSettle();

      await tester.longPress(find.descendant(
          of: find.byKey(const ValueKey('list-default')),
          matching: find.text('任务')));
      await tester.pumpAndSettle();
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('归档'), findsNothing);
      expect(find.text('删除'), findsNothing);

      await teardown(tester);
    });

    testWidgets('已归档页: 倒计时展示, Esc 关闭, 右键恢复回侧栏', (tester) async {
      await initHarness(tester, archive: true);
      pumpHome(tester);
      await settle(tester);

      expect(find.text('阿里云优化'), findsNothing);
      await tester.tap(find.text('已归档'));
      await tester.pumpAndSettle();
      expect(find.byType(ArchivedListsPage), findsOneWidget);
      expect(find.text('阿里云优化'), findsOneWidget);
      expect(find.text('2 个任务 · 90 天后自动清理'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ArchivedListsPage), findsNothing);

      await tester.tap(find.text('已归档'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('阿里云优化'));
      await tester.pumpAndSettle();
      expect(find.text('恢复'), findsOneWidget);
      await tester.tap(find.text('恢复'));
      await settle(tester);
      await settle(tester);
      expect(find.text('暂无已归档清单'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('阿里云优化'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('点已归档清单进入清单视图, 取消完成任务自动回侧栏', (tester) async {
      await initHarness(tester, archive: true);
      pumpHome(tester);
      await settle(tester);

      await tester.tap(find.text('已归档'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('阿里云优化'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.byType(ArchivedListsPage), findsNothing);
      expect(appState.view, 'list');
      expect(appState.listId, listId);
      expect(find.byKey(ValueKey('list-$listId')), findsNothing);

      await tester.tap(find.textContaining('已完成'));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.check_circle).first);
      await settle(tester);
      await settle(tester);
      expect(find.byKey(ValueKey('list-$listId')), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('归档当前查看的清单回落我的一天', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await tester.tap(find.text('阿里云优化'));
      await settle(tester);
      expect(appState.view, 'list');
      await tester.longPress(find.descendant(
          of: find.byKey(ValueKey('list-$listId')),
          matching: find.text('阿里云优化')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('归档'));
      await settle(tester);
      await settle(tester);
      expect(appState.view, 'myDay');
      expect(appState.listId, isNull);
      expect(find.text('阿里云优化'), findsNothing);

      await teardown(tester);
    });
  });
}