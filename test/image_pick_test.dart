import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/file_actions.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/theme.dart';

void main() {
  final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
  final pngHash = sha256.convert(png).toString();
  final plusButton = find.widgetWithIcon(IconButton, Icons.add);

  group('添加框加号选图', () {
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
      controller.dispose();
      appState.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
    }

    void pumpHome(WidgetTester tester,
        {PickAttachmentsFn? pickImages, PickAttachmentsFn? pickFiles}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: HomePage(
            controller: controller,
            service: service,
            appState: appState,
            pickImages: pickImages,
            pickFiles: pickFiles),
      ));
    }

    testWidgets('加号选图只暂存不建任务, 回车按输入标题创建并保留原名', (tester) async {
      await initHarness(tester);
      pumpHome(tester,
          pickImages: () async =>
              [PickedAttachment(name: '海边.png', bytes: png)]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);
      expect(find.byKey(const ValueKey('staged-image-0')), findsOneWidget);
      expect(find.text('回车创建，离开自动创建'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '买牛奶');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task = (await db.select(db.task).get())
          .singleWhere((t) => !t.deleted && t.title == '买牛奶');
      expect(task.myDayOn, service.todayMs);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, task.id);
      expect(atts.single.name, '海边.png');
      expect(atts.single.blobHash, pngHash);
      expect(await store.blobBytes(pngHash), png);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);

      await teardown(tester);
    });

    testWidgets('多次点加号累加, 失焦自动建「图片」任务', (tester) async {
      await initHarness(tester);
      final png2 = Uint8List.fromList([137, 80, 78, 71, 9, 9]);
      var calls = 0;
      pumpHome(tester, pickImages: () async {
        calls++;
        return [
          PickedAttachment(
              name: calls == 1 ? 'a.png' : 'b.png',
              bytes: calls == 1 ? png : png2)
        ];
      });
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);
      await tester.tap(plusButton);
      await settle(tester);

      expect(find.byKey(const ValueKey('staged-image-1')), findsOneWidget);
      expect(await db.select(db.task).get(), isEmpty);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);

      final task = (await db.select(db.task).get())
          .singleWhere((t) => !t.deleted && t.title == '图片');
      final atts = await db.select(db.attachment).get();
      expect(atts.length, 2);
      expect(atts.every((a) => a.taskId == task.id), isTrue);
      expect(atts.map((a) => a.name).toSet(), {'a.png', 'b.png'});

      await teardown(tester);
    });

    testWidgets('超过 25MB 跳过不入暂存并提示, 合法图保留', (tester) async {
      await initHarness(tester);
      final huge = Uint8List(TodoService.maxAttachmentBytes + 1);
      pumpHome(tester,
          pickImages: () async => [
                PickedAttachment(name: 'huge.png', bytes: huge),
                PickedAttachment(name: 'ok.png', bytes: png),
              ]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(find.text('图片超过 25MB 上限'), findsOneWidget);
      expect(find.byKey(const ValueKey('staged-image-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('staged-image-1')), findsNothing);
      expect(await db.select(db.task).get(), isEmpty);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task =
          (await db.select(db.task).get()).singleWhere((t) => !t.deleted);
      expect(task.title, '图片');
      expect((await db.select(db.attachment).get()).single.name, 'ok.png');

      await teardown(tester);
    });

    testWidgets('取消选图无副作用', (tester) async {
      await initHarness(tester);
      pumpHome(tester, pickImages: () async => []);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);

      await teardown(tester);
    });

    testWidgets('手机端加号仍走图片选择器不走文件选择', (tester) async {
      await initHarness(tester);
      pumpHome(tester,
          pickImages: () async =>
              [PickedAttachment(name: '海边.png', bytes: png)],
          pickFiles: () async => fail('手机端不应走文件选择'));
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(find.byKey(const ValueKey('staged-image-0')), findsOneWidget);
      expect(await db.select(db.task).get(), isEmpty);

      await teardown(tester);
    });
  });

  group('桌面端添加框加号选附件', () {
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

    Future<void> teardownDesktop(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      debugDefaultTargetPlatformOverride = null;
      controller.dispose();
      appState.dispose();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
    }

    void pumpHome(WidgetTester tester,
        {PickAttachmentsFn? pickImages, PickAttachmentsFn? pickFiles}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: HomePage(
            controller: controller,
            service: service,
            appState: appState,
            pickImages: pickImages,
            pickFiles: pickFiles),
      ));
    }

    testWidgets('加号走文件选择, 文件条暂存可删, 回车按输入标题创建', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      final pdf = Uint8List.fromList([1, 2, 3, 4]);
      final xlsx = Uint8List.fromList([5, 6, 7]);
      pumpHome(tester,
          pickImages: () async => fail('桌面端不应走图片选择'),
          pickFiles: () async => [
                PickedAttachment(name: '合同.pdf', bytes: pdf),
                PickedAttachment(name: '表.xlsx', bytes: xlsx),
              ]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(find.text('合同.pdf'), findsOneWidget);
      expect(find.text('表.xlsx'), findsOneWidget);
      expect(find.text('回车创建，离开自动创建'), findsOneWidget);

      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('staged-image-0')),
          matching: find.byIcon(Icons.close)));
      await tester.pump();
      expect(find.text('合同.pdf'), findsNothing);

      await tester.enterText(find.byType(TextField), '报销');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task = (await db.select(db.task).get())
          .singleWhere((t) => !t.deleted && t.title == '报销');
      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, task.id);
      expect(atts.single.name, '表.xlsx');
      expect(await store.blobBytes(sha256.convert(xlsx).toString()), xlsx);
      expect(find.text('已创建任务并附加附件'), findsOneWidget);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);

      await teardownDesktop(tester);
    });

    testWidgets('空标题失焦混合附件建「文件」任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester,
          pickFiles: () async => [
                PickedAttachment(name: 'a.png', bytes: png),
                PickedAttachment(
                    name: '笔记.txt', bytes: Uint8List.fromList([9])),
              ]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);

      final task = (await db.select(db.task).get())
          .singleWhere((t) => !t.deleted && t.title == '文件');
      final atts = await db.select(db.attachment).get();
      expect(atts.length, 2);
      expect(atts.every((a) => a.taskId == task.id), isTrue);

      await teardownDesktop(tester);
    });

    testWidgets('空标题全图片仍建「图片」任务且提示原文案', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester,
          pickFiles: () async =>
              [PickedAttachment(name: '海边.png', bytes: png)]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);
      expect(find.byKey(const ValueKey('staged-image-0')), findsOneWidget);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task = (await db.select(db.task).get())
          .singleWhere((t) => !t.deleted && t.title == '图片');
      expect((await db.select(db.attachment).get()).single.taskId, task.id);
      expect(find.text('已创建任务并附加图片'), findsOneWidget);

      await teardownDesktop(tester);
    });

    testWidgets('超过 25MB 文件跳过提示文件口径, 合法文件保留', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      final huge = Uint8List(TodoService.maxAttachmentBytes + 1);
      pumpHome(tester,
          pickFiles: () async => [
                PickedAttachment(name: 'huge.zip', bytes: huge),
                PickedAttachment(
                    name: 'ok.txt', bytes: Uint8List.fromList([1])),
              ]);
      await settle(tester);

      await tester.tap(plusButton);
      await settle(tester);

      expect(find.text('文件超过 25MB 上限'), findsOneWidget);
      expect(find.text('huge.zip'), findsNothing);
      expect(find.text('ok.txt'), findsOneWidget);
      expect(await db.select(db.task).get(), isEmpty);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task =
          (await db.select(db.task).get()).singleWhere((t) => !t.deleted);
      expect(task.title, '文件');
      expect((await db.select(db.attachment).get()).single.name, 'ok.txt');

      await teardownDesktop(tester);
    });
  });
}