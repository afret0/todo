import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/theme.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const shareChannel = MethodChannel('todo/share');
  final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
  final png2 = Uint8List.fromList([137, 80, 78, 71, 4, 5, 6]);
  final pngHash = sha256.convert(png).toString();
  final png2Hash = sha256.convert(png2).toString();

  group('系统分享图片建任务', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late AppState appState;
    late TodoService service;
    late List<Map<String, Object>> shareQueue;

    Future<void> initHarness(WidgetTester tester) async {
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
      });
    }

    void mockShareChannel(List<Map<String, Object>> initial) {
      shareQueue = List.of(initial);
      binding.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, (call) async {
        if (call.method == 'takePending') {
          final out = List<Map<String, Object>>.of(shareQueue);
          shareQueue.clear();
          return out;
        }
        return null;
      });
      addTearDown(() => binding.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, null));
    }

    Future<void> notifyPending(WidgetTester tester) async {
      final message = const StandardMethodCodec()
          .encodeMethodCall(const MethodCall('pending'));
      await binding.defaultBinaryMessenger
          .handlePlatformMessage('todo/share', message, (_) {});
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

    Map<String, Object> image(String name, Uint8List bytes) =>
        {'name': name, 'bytes': bytes};

    testWidgets('冷启动单图建任务, 详情页标题聚焦全选可直接打字', (tester) async {
      await initHarness(tester);
      mockShareChannel([image('相册图.jpg', png)]);
      pumpHome(tester);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));

      final tasks = await db.select(db.task).get();
      final task = tasks.singleWhere((t) => !t.deleted);
      expect(task.title, '图片');
      expect(task.listId, TodoService.defaultListId);
      expect(task.myDayOn, service.todayMs);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, task.id);
      expect(atts.single.name, '相册图.jpg');
      expect(atts.single.blobHash, pngHash);
      expect(await store.blobBytes(pngHash), png);

      final titleField = find.widgetWithText(TextField, '图片');
      expect(titleField, findsOneWidget);
      final field = tester.widget<TextField>(titleField);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection.baseOffset, 0);
      expect(field.controller!.selection.extentOffset, '图片'.length);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.enterText(titleField, '买牛奶');
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);
      expect(
          (await db.select(db.task).get())
              .singleWhere((t) => !t.deleted)
              .title,
          '买牛奶');

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.widgetWithText(TextField, '添加任务'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('多张图合并为一个任务多附件', (tester) async {
      await initHarness(tester);
      mockShareChannel([image('a.jpg', png), image('b.png', png2)]);
      pumpHome(tester);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));

      final tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.single.title, '图片');
      final atts = await db.select(db.attachment).get();
      expect(atts.length, 2);
      expect(atts.every((a) => a.taskId == tasks.single.id), isTrue);
      expect(atts.map((a) => a.blobHash).toSet(), {pngHash, png2Hash});
      expect(find.widgetWithText(TextField, '图片'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('全部超上限不建任务只提示', (tester) async {
      await initHarness(tester);
      mockShareChannel(
          [image('huge.png', Uint8List(TodoService.maxAttachmentBytes + 1))]);
      pumpHome(tester);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);
      expect(find.text('图片超过 25MB 上限'), findsOneWidget);
      expect(find.widgetWithText(TextField, '添加任务'), findsOneWidget);
      expect(find.widgetWithText(TextField, '图片'), findsNothing);

      await teardown(tester);
    });

    testWidgets('部分超上限跳过超限图仍建任务', (tester) async {
      await initHarness(tester);
      mockShareChannel([
        image('huge.png', Uint8List(TodoService.maxAttachmentBytes + 1)),
        image('ok.jpg', png),
      ]);
      pumpHome(tester);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));

      final tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.single.title, '图片');
      final atts = await db.select(db.attachment).get();
      expect(atts.single.name, 'ok.jpg');
      expect(find.text('部分图片超过 25MB 上限，已跳过'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('热启动通知建任务并折叠旧详情页, 一次返回回首页', (tester) async {
      await initHarness(tester);
      late String oldTaskId;
      await tester.runAsync(() async {
        oldTaskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲', myDay: true);
      });
      mockShareChannel([]);
      pumpHome(tester);
      await settle(tester);

      await tester.tap(find.text('任务甲'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.widgetWithText(TextField, '任务甲'), findsOneWidget);

      shareQueue.add(image('热启动.jpg', png));
      await notifyPending(tester);
      await settle(tester);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, '任务甲'), findsNothing);
      expect(find.widgetWithText(TextField, '图片'), findsOneWidget);
      final tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.length, 2);
      final newTask = tasks.singleWhere((t) => t.id != oldTaskId);
      expect(
          (await db.select(db.attachment).get()).single.taskId, newTask.id);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '添加任务'), findsOneWidget);
      expect(find.text('任务甲'), findsOneWidget);
      expect(find.widgetWithText(TextField, '图片'), findsNothing);

      await teardown(tester);
    });
  });
}
