import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/fake_backend.dart';

void main() {
  group('前台触发同步', () {
    late AppDb db;
    late DriftSyncStore store;
    late FakeBackend backend;
    late SyncController controller;
    late AppState appState;
    late TodoService service;
    Completer<void>? hold;

    Future<void> initHarness(WidgetTester tester) async {
      db = AppDb(NativeDatabase.memory());
      store = DriftSyncStore(db);
      backend = FakeBackend();
      controller = SyncController(
          store: store,
          backendFactory: (_) => backend,
          roundStall: () => hold?.future ?? Future<void>.value());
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
        await controller.saveConfig(const SyncConfig(
            backend: 'webdav', webdavUrl: 'https://dav.example.com/todo/'));
      });
      backend.ops.clear();
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    Future<void> teardown(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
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

    testWidgets('冷启动首帧后同步一轮', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      expect(backend.ops, contains('LIST devices'));

      await teardown(tester);
    });

    testWidgets('macOS 切回前台 resumed 同步一轮', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();

      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await settle(tester);

      expect(backend.ops, contains('LIST devices'));

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Linux 原生 active 通知同步一轮', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'todo/app_active',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('active')),
        (_) {},
      );
      await settle(tester);

      expect(backend.ops, contains('LIST devices'));

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('在途防重入: 连续两次切回只跑一轮', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();
      hold = Completer<void>();

      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(controller.syncing, isTrue);
      expect(backend.ops, isNot(contains('LIST devices')));

      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(backend.ops, isNot(contains('LIST devices')));

      hold!.complete();
      hold = null;
      await settle(tester);
      expect(
          backend.ops.where((op) => op == 'LIST devices').length, 1);

      await teardown(tester);
    });

    testWidgets('自动轮失败不弹提示, 手动轮失败仍弹', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      backend.objects['devices/other/head.json'] = '{}';
      backend.onGet = (key) {
        if (key == 'devices/other/head.json') {
          throw const SocketException('OS Error: test network down');
        }
      };
      pumpHome(tester);
      await settle(tester);

      expect(controller.lastError, contains('OS Error'));
      expect(controller.lastTrigger, '启动');
      expect(find.textContaining('同步失败'), findsNothing);

      await tester.tap(find.byIcon(Icons.sync));
      await settle(tester);

      expect(controller.lastTrigger, '手动');
      expect(find.textContaining('同步失败：'), findsOneWidget);

      backend.onGet = null;
      await teardown(tester);
    });

    testWidgets('自动轮成功不弹提示, 手动轮成功弹悬浮窄条', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      await service.addTask(listId: 'default', title: '启动前推送');
      pumpHome(tester);
      await settle(tester);

      expect(controller.lastTrigger, '启动');
      expect(controller.lastReport!.pushed, greaterThan(0));
      expect(find.textContaining('同步完成'), findsNothing);

      await service.addTask(listId: 'default', title: '手动前推送');
      await tester.tap(find.byIcon(Icons.sync));
      await settle(tester);

      expect(controller.lastTrigger, '手动');
      expect(find.textContaining('同步完成 ↑'), findsOneWidget);
      final snack = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snack.behavior, SnackBarBehavior.floating);
      final left = tester.getTopLeft(find.textContaining('同步完成 ↑')).dx;
      expect(left, greaterThan(TLayout.sidebarWidth));

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('同步完成'), findsNothing);

      await teardown(tester);
    });

    testWidgets('轮内变更防重入跳过后自动补跑一轮', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();
      hold = Completer<void>();

      unawaited(controller.syncNow(trigger: '手动'));
      expect(controller.syncing, isTrue);

      await service.addTask(listId: 'default', title: '轮内变更');
      await tester.pump(const Duration(seconds: 3));
      expect(
          backend.ops
              .where((op) => op.startsWith('PUT devices/') && op.contains('/seg-'))
              .length,
          0);

      hold!.complete();
      hold = null;
      await settle(tester);
      await settle(tester);

      expect(backend.ops.where((op) => op == 'LIST devices').length, 2);
      expect(
          backend.ops
              .where((op) => op.startsWith('PUT devices/') && op.contains('/seg-'))
              .length,
          1);
      expect(controller.lastError, isNull);

      await teardown(tester);
    });
  });
}