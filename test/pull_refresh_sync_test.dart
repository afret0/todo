import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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
  group('下拉刷新同步', () {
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

    Finder taskList() => find.descendant(
        of: find.byType(RefreshIndicator), matching: find.byType(ListView));

    Future<void> pullDown(WidgetTester tester) async {
      await tester.fling(taskList(), const Offset(0, 300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> finishRefresh(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('触摸下拉触发一轮下拉同步', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();

      await pullDown(tester);
      await finishRefresh(tester);

      expect(backend.ops, contains('LIST devices'));
      expect(controller.lastTrigger, '下拉');
      expect(controller.syncing, isFalse);
      expect(find.byType(RefreshProgressIndicator), findsNothing);

      await teardown(tester);
    });

    testWidgets('桌面鼠标按住下拉也触发', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();

      final gesture = await tester.startGesture(
          tester.getCenter(taskList()),
          kind: PointerDeviceKind.mouse);
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await finishRefresh(tester);

      expect(backend.ops, contains('LIST devices'));
      expect(controller.lastTrigger, '下拉');

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('在途时下拉等待该轮结束且不另开新轮', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);
      backend.ops.clear();
      hold = Completer<void>();

      unawaited(controller.syncNow(trigger: '手动'));
      expect(controller.syncing, isTrue);

      await pullDown(tester);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(backend.ops, isNot(contains('LIST devices')));

      hold!.complete();
      hold = null;
      await finishRefresh(tester);

      expect(
          backend.ops.where((op) => op == 'LIST devices').length, 1);
      expect(controller.lastTrigger, '手动');
      expect(find.byType(RefreshProgressIndicator), findsNothing);

      await teardown(tester);
    });

    testWidgets('下拉轮失败弹失败 toast', (tester) async {
      await initHarness(tester);
      backend.objects['devices/other/head.json'] = '{}';
      backend.onGet = (key) {
        if (key == 'devices/other/head.json') {
          throw const SocketException('OS Error: test network down');
        }
      };
      pumpHome(tester);
      await settle(tester);
      expect(find.textContaining('同步失败'), findsNothing);

      await pullDown(tester);
      await settle(tester);

      expect(controller.lastTrigger, '下拉');
      expect(find.textContaining('同步失败：'), findsOneWidget);

      backend.onGet = null;
      await teardown(tester);
    });

    testWidgets('搜索态下拉同样触发', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await tester.tap(find.byIcon(Icons.search));
      await tester.pump();
      await settle(tester);
      backend.ops.clear();

      await pullDown(tester);
      await finishRefresh(tester);

      expect(backend.ops, contains('LIST devices'));
      expect(controller.lastTrigger, '下拉');

      await teardown(tester);
    });
  });
}