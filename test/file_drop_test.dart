import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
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
  final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
  final png2 = Uint8List.fromList([137, 80, 78, 71, 4, 5, 6]);
  final pdf = Uint8List.fromList([37, 80, 68, 70, 45, 49]);
  final pngHash = sha256.convert(png).toString();

  group('拖拽文件建任务', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late AppState appState;
    late TodoService service;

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

    Map<String, Object?> dropItem(String name, Uint8List bytes,
        {int? size, String type = 'image/jpeg'}) => {
          'uri': '/tmp/$name',
          'name': name,
          'type': type,
          'size': size ?? bytes.length,
          'data': bytes,
          'relativePath': null,
          'lastModified': 0,
        };

    Future<void> sendDrop(
        WidgetTester tester, List<Map<String, Object?>> items) async {
      Future<void> send(String method, Object args) async {
        final message = const StandardMethodCodec()
            .encodeMethodCall(MethodCall(method, args));
        await binding.defaultBinaryMessenger
            .handlePlatformMessage('desktop_drop', message, (_) {});
      }

      await send('entered', <double>[100, 100]);
      await tester.pump();
      await send('performOperation_web', items);
      await tester.pump();
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    testWidgets('拖入任意文件建「文件」任务, 详情标题聚焦全选, 一次返回回首页',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await sendDrop(tester, [dropItem('报告.pdf', pdf, type: 'application/pdf')]);

      final tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      final task = tasks.single;
      expect(task.title, '文件');
      expect(task.listId, TodoService.defaultListId);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, task.id);
      expect(atts.single.name, '报告.pdf');
      expect(await store.blobBytes(atts.single.blobHash), pdf);

      final titleField = find.widgetWithText(TextField, '文件');
      final field = tester.widget<TextField>(titleField);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection.baseOffset, 0);
      expect(field.controller!.selection.extentOffset, '文件'.length);
      expect(tester.testTextInput.isVisible, isTrue);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.widgetWithText(TextField, '添加任务'), findsOneWidget);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('多文件合一任务, 全图标题「图片」混合标题「文件」', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await sendDrop(tester, [
        dropItem('a.jpg', png),
        dropItem('b.png', png2, type: 'image/png'),
      ]);
      var tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.single.title, '图片');
      expect((await db.select(db.attachment).get()).length, 2);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      await sendDrop(tester, [
        dropItem('c.jpg', png),
        dropItem('d.pdf', pdf, type: 'application/pdf'),
      ]);
      tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.length, 2);
      expect(tasks.any((t) => t.title == '文件'), isTrue);
      expect((await db.select(db.attachment).get()).length, 4);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('详情页打开时拖入挂当前任务, 返回后再拖建新任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String oldTaskId;
      await tester.runAsync(() async {
        oldTaskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲', myDay: true);
      });
      pumpHome(tester);
      await settle(tester);

      await tester.tap(find.text('任务甲'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      await sendDrop(tester, [dropItem('挂当前.jpg', png)]);
      var tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.single.id, oldTaskId);
      var atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, oldTaskId);
      expect(find.text('已附加 1 个附件'), findsOneWidget);
      expect(find.widgetWithText(TextField, '任务甲'), findsOneWidget);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      await sendDrop(tester, [dropItem('新任务.jpg', png2)]);
      tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.length, 2);
      final newTask = tasks.singleWhere((t) => t.id != oldTaskId);
      expect(newTask.title, '图片');
      atts = await db.select(db.attachment).get();
      expect(atts.where((a) => a.taskId == newTask.id).single.blobHash,
          sha256.convert(png2).toString());
      expect(find.widgetWithText(TextField, '图片'), findsOneWidget);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('超上限跳过, 全超不建任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await sendDrop(tester, [
        dropItem('huge.bin', pdf,
            size: TodoService.maxAttachmentBytes + 1,
            type: 'application/octet-stream'),
      ]);
      expect(await db.select(db.task).get(), isEmpty);
      expect(find.text('文件超过 25MB 上限'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      await sendDrop(tester, [
        dropItem('huge.bin', pdf,
            size: TodoService.maxAttachmentBytes + 1,
            type: 'application/octet-stream'),
        dropItem('ok.jpg', png),
      ]);
      final tasks =
          (await db.select(db.task).get()).where((t) => !t.deleted).toList();
      expect(tasks.single.title, '图片');
      final atts = await db.select(db.attachment).get();
      expect(atts.single.name, 'ok.jpg');
      expect(atts.single.blobHash, pngHash);
      expect(find.text('部分文件超过 25MB 上限，已跳过'), findsWidgets);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('拖入文件夹被跳过不建任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      await sendDrop(tester, [
        {
          'uri': '/tmp/folder',
          'name': 'folder',
          'type': 'directory',
          'size': 0,
          'data': null,
          'children': [],
          'relativePath': null,
          'lastModified': 0,
        }
      ]);
      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
