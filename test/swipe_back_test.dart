import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/swipe_back.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/settings_page.dart';
import 'package:todo/ui/task_detail_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/memory_store.dart';

void main() {
  Future<void> swipe(WidgetTester tester, Offset pan,
      {PointerDeviceKind kind = PointerDeviceKind.trackpad}) async {
    final location = tester.getCenter(find.byType(Scaffold).last);
    final gesture = await tester.startGesture(location, kind: kind);
    for (var i = 1; i <= 4; i++) {
      if (kind == PointerDeviceKind.trackpad) {
        await gesture.panZoomUpdate(location, pan: pan * (i / 4));
      } else {
        await gesture.moveBy(pan / 4);
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
  }

  Future<void> pressMouseButton(WidgetTester tester,
      {int buttons = kBackMouseButton,
      PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
    final location = tester.getCenter(find.byType(Scaffold).last);
    final gesture =
        await tester.startGesture(location, kind: kind, buttons: buttons);
    await gesture.up();
    await tester.pump();
  }

  group('SwipeBackScope', () {
    Future<int> runSwipe(WidgetTester tester, List<Offset> pans,
        {TargetPlatform platform = TargetPlatform.macOS,
        PointerDeviceKind kind = PointerDeviceKind.trackpad}) async {
      debugDefaultTargetPlatformOverride = platform;
      var backs = 0;
      await tester.pumpWidget(MaterialApp(
          home: SwipeBackScope(
              onBack: () => backs++,
              child: const Scaffold(body: SizedBox.expand()))));
      for (final pan in pans) {
        await swipe(tester, pan, kind: kind);
      }
      debugDefaultTargetPlatformOverride = null;
      return backs;
    }

    testWidgets('净右滑 100px 抬手返回一次', (tester) async {
      expect(await runSwipe(tester, [const Offset(100, 0)]), 1);
    });

    testWidgets('净右滑 79px 不返回, 恰好 80px 返回', (tester) async {
      expect(await runSwipe(tester, [const Offset(79, 0)]), 0);
      expect(await runSwipe(tester, [const Offset(80, 0)]), 1);
    });

    testWidgets('竖向主导不返回', (tester) async {
      expect(await runSwipe(tester, [const Offset(100, -120)]), 0);
    });

    testWidgets('左滑不返回', (tester) async {
      expect(await runSwipe(tester, [const Offset(-120, 0)]), 0);
    });

    testWidgets('跨手势不累计, 连续两次达阈值各返回一次', (tester) async {
      expect(
          await runSwipe(tester, [const Offset(50, 0), const Offset(50, 0)]),
          0);
      expect(
          await runSwipe(
              tester, [const Offset(100, 0), const Offset(100, 0)]),
          2);
    });

    testWidgets('触摸拖拽不触发', (tester) async {
      expect(
          await runSwipe(tester, [const Offset(200, 0)],
              kind: PointerDeviceKind.touch),
          0);
    });

    testWidgets('android 平台不启用', (tester) async {
      expect(
          await runSwipe(tester, [const Offset(120, 0)],
              platform: TargetPlatform.android),
          0);
    });
  });

  group('页面触摸板返回', () {
    testWidgets('详情页右滑返回并落盘未保存标题', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final db = AppDb(NativeDatabase.memory());
      final store = DriftSyncStore(db);
      final controller = SyncController(store: store);
      late TodoService service;
      late String taskId;
      await tester.runAsync(() async {
        await controller.init();
        service = TodoService(
            db: db,
            store: store,
            deviceId: controller.deviceId!,
            onChanged: controller.markLocalChanged);
        await service.seedDefaultList();
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await tester.pumpWidget(MaterialApp(
          theme: buildTodoTheme(dark: true),
          home: const Scaffold(body: Center(child: Text('主页')))));
      Navigator.of(tester.element(find.text('主页'))).push(MaterialPageRoute(
          builder: (_) => TaskDetailPage(
              service: service, controller: controller, taskId: taskId)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.enterText(find.byType(TextField).first, '改过的标题');
      await swipe(tester, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(find.text('主页'), findsOneWidget);
      expect(find.byType(TaskDetailPage), findsNothing);
      final row = await (db.select(db.task)
            ..where((t) => t.id.equals(taskId)))
          .getSingle();
      expect(row.title, '改过的标题');
      controller.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('设置页右滑返回', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySyncStore();
      final controller = SyncController(store: store);
      final appState = AppState(store);
      await tester.runAsync(() async {
        await controller.init();
        await appState.init();
      });
      await tester.pumpWidget(MaterialApp(
          theme: buildTodoTheme(),
          home: const Scaffold(body: Center(child: Text('主页')))));
      Navigator.of(tester.element(find.text('主页'))).push(MaterialPageRoute(
          builder: (_) =>
              SettingsPage(controller: controller, appState: appState)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await swipe(tester, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(find.text('主页'), findsOneWidget);
      expect(find.byType(SettingsPage), findsNothing);
      controller.dispose();
      appState.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('SwipeBackScope 鼠标后退键', () {
    Future<int> runPress(WidgetTester tester,
        {int buttons = kBackMouseButton,
        PointerDeviceKind kind = PointerDeviceKind.mouse,
        TargetPlatform platform = TargetPlatform.macOS}) async {
      debugDefaultTargetPlatformOverride = platform;
      var backs = 0;
      await tester.pumpWidget(MaterialApp(
          home: SwipeBackScope(
              onBack: () => backs++,
              child: const Scaffold(body: SizedBox.expand()))));
      await pressMouseButton(tester, buttons: buttons, kind: kind);
      debugDefaultTargetPlatformOverride = null;
      return backs;
    }

    testWidgets('后退键按下返回一次', (tester) async {
      expect(await runPress(tester), 1);
    });

    testWidgets('前进键不返回', (tester) async {
      expect(await runPress(tester, buttons: kForwardMouseButton), 0);
    });

    testWidgets('中键与右键不返回', (tester) async {
      expect(await runPress(tester, buttons: kMiddleMouseButton), 0);
      expect(await runPress(tester, buttons: kSecondaryMouseButton), 0);
    });

    testWidgets('非鼠标设备同键位不触发', (tester) async {
      expect(await runPress(tester, kind: PointerDeviceKind.touch), 0);
    });

    testWidgets('android 平台不启用', (tester) async {
      expect(await runPress(tester, platform: TargetPlatform.android), 0);
    });
  });

  group('页面鼠标后退键返回', () {
    testWidgets('详情页后退键返回并落盘未保存标题', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final db = AppDb(NativeDatabase.memory());
      final store = DriftSyncStore(db);
      final controller = SyncController(store: store);
      late TodoService service;
      late String taskId;
      await tester.runAsync(() async {
        await controller.init();
        service = TodoService(
            db: db,
            store: store,
            deviceId: controller.deviceId!,
            onChanged: controller.markLocalChanged);
        await service.seedDefaultList();
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await tester.pumpWidget(MaterialApp(
          theme: buildTodoTheme(dark: true),
          home: const Scaffold(body: Center(child: Text('主页')))));
      Navigator.of(tester.element(find.text('主页'))).push(MaterialPageRoute(
          builder: (_) => TaskDetailPage(
              service: service, controller: controller, taskId: taskId)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.enterText(find.byType(TextField).first, '改过的标题');
      await pressMouseButton(tester);
      await tester.pumpAndSettle();
      expect(find.text('主页'), findsOneWidget);
      expect(find.byType(TaskDetailPage), findsNothing);
      final row = await (db.select(db.task)
            ..where((t) => t.id.equals(taskId)))
          .getSingle();
      expect(row.title, '改过的标题');
      controller.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('设置页后退键返回', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySyncStore();
      final controller = SyncController(store: store);
      final appState = AppState(store);
      await tester.runAsync(() async {
        await controller.init();
        await appState.init();
      });
      await tester.pumpWidget(MaterialApp(
          theme: buildTodoTheme(),
          home: const Scaffold(body: Center(child: Text('主页')))));
      Navigator.of(tester.element(find.text('主页'))).push(MaterialPageRoute(
          builder: (_) =>
              SettingsPage(controller: controller, appState: appState)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await pressMouseButton(tester);
      await tester.pumpAndSettle();
      expect(find.text('主页'), findsOneWidget);
      expect(find.byType(SettingsPage), findsNothing);
      controller.dispose();
      appState.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      debugDefaultTargetPlatformOverride = null;
    });
  });
}