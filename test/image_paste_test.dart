import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/clipboard_image.dart';
import 'package:todo/core/image_paste.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/task_detail_page.dart';
import 'package:todo/ui/theme.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
  final pngHash = sha256.convert(png).toString();

  void mockClipboardText(String? text) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return text == null ? null : {'text': text};
      }
      if (call.method == 'Clipboard.hasStrings') {
        return {'value': text != null && text.isNotEmpty};
      }
      return null;
    });
    addTearDown(() => binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
  }

  Future<void> pressCmdV(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  group('pastedImageName', () {
    test('固定时刻生成补零时间戳名', () {
      expect(pastedImageName(DateTime(2026, 12, 10, 9, 5, 3)),
          '粘贴图片-20261210-090503.png');
      expect(pastedImageName(),
          matches(RegExp(r'^粘贴图片-\d{8}-\d{6}\.png$')));
    });
  });

  group('ImageFirstPasteAction', () {
    testWidgets('android 跳过读图直接文本粘贴', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      mockClipboardText('安卓文本');
      final c = TextEditingController();
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ImagePasteScope(
            isLive: () => true,
            onImage: (_) => fail('android 不应走图片分支'),
            readImage: () async => throw StateError('不应读剪贴板'),
            child: TextField(controller: c, autofocus: true),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(c.text, '安卓文本');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('读图失败静默回退文本粘贴', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      mockClipboardText('兜底文本');
      final c = TextEditingController();
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ImagePasteScope(
            isLive: () => true,
            onImage: (_) => fail('读图失败不应走图片分支'),
            readImage: () async => throw StateError('boom'),
            child: TextField(controller: c, autofocus: true),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await pressCmdV(tester);
      await tester.pumpAndSettle();

      expect(c.text, '兜底文本');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('读图期间失焦丢弃本次粘贴', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      mockClipboardText('不该出现');
      final gate = Completer<Uint8List?>();
      var imageCalls = 0;
      final c = TextEditingController();
      final focus = FocusNode();
      addTearDown(c.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ImagePasteScope(
            isLive: () => focus.hasFocus,
            onImage: (_) => imageCalls++,
            readImage: () => gate.future,
            child: TextField(
                controller: c, focusNode: focus, autofocus: true),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await pressCmdV(tester);
      focus.unfocus();
      await tester.pump();
      gate.complete(png);
      await tester.pumpAndSettle();

      expect(imageCalls, 0);
      expect(c.text, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('添加框与详情页粘贴', () {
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

    void pumpHome(WidgetTester tester, {ReadClipboardImageFn? readImage}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: HomePage(
            controller: controller,
            service: service,
            appState: appState,
            readClipboardImage: readImage),
      ));
    }

    Future<void> pumpDetail(WidgetTester tester, String taskId,
        {ReadClipboardImageFn? readImage}) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: TaskDetailPage(
            service: service,
            controller: controller,
            taskId: taskId,
            readClipboardImage: readImage),
      ));
      await settle(tester);
    }

    testWidgets('粘贴只暂存不建任务, 显示缩略图与提示', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);
      expect(find.byKey(const ValueKey('staged-image-0')), findsOneWidget);
      expect(find.text('回车创建，离开自动创建'), findsOneWidget);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('暂存后失焦自动建「图片」任务并附加, 落字节缓存', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);

      final tasks = await db.select(db.task).get();
      final task =
          tasks.singleWhere((t) => !t.deleted && t.title == '图片');
      expect(task.listId, TodoService.defaultListId);
      expect(task.myDayOn, service.todayMs);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, task.id);
      expect(atts.single.name, matches(RegExp(r'^粘贴图片-\d{8}-\d{6}\.png$')));
      expect(atts.single.blobHash, pngHash);
      expect(await store.blobBytes(pngHash), png);
      expect(find.text('已创建任务并附加图片'), findsOneWidget);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('暂存后输入名称回车创建, 清空输入与暂存', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);
      await tester.enterText(find.byType(TextField), '买牛奶');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final tasks = await db.select(db.task).get();
      final task =
          tasks.singleWhere((t) => !t.deleted && t.title == '买牛奶');
      expect((await db.select(db.attachment).get()).single.taskId, task.id);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('输了字没回车失焦用已输入文字作标题', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.enterText(find.byType(TextField), '草稿标题');
      await pressCmdV(tester);
      await settle(tester);
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);

      final tasks = await db.select(db.task).get();
      expect(tasks.singleWhere((t) => !t.deleted).title, '草稿标题');
      expect((await db.select(db.attachment).get()).single.blobHash, pngHash);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('多次粘贴累加多张附件到同一任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      final png2 = Uint8List.fromList([137, 80, 78, 71, 9, 9]);
      var calls = 0;
      pumpHome(tester, readImage: () async => calls++ == 0 ? png : png2);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);
      await pressCmdV(tester);
      await settle(tester);
      expect(find.byKey(const ValueKey('staged-image-1')), findsOneWidget);
      expect(await db.select(db.task).get(), isEmpty);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      final task =
          (await db.select(db.task).get()).singleWhere((t) => !t.deleted);
      expect(task.title, '图片');
      final atts = await db.select(db.attachment).get();
      expect(atts.length, 2);
      expect(atts.every((a) => a.taskId == task.id), isTrue);
      expect(atts.map((a) => a.blobHash).toSet(),
          {pngHash, sha256.convert(png2).toString()});

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('缩略图×删除暂存, 失焦不建任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('staged-image-0')),
          matching: find.byIcon(Icons.close)));
      await tester.pump();
      await settle(tester);
      expect(find.byKey(const ValueKey('staged-image-0')), findsNothing);

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);
      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('切视图先按粘贴时视图提交暂存', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      pumpHome(tester, readImage: () async => png);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);
      await tester.tap(find.text('重要'));
      await tester.pump();
      await settle(tester);

      final task =
          (await db.select(db.task).get()).singleWhere((t) => !t.deleted);
      expect(task.title, '图片');
      expect(task.myDayOn, service.todayMs);
      expect(task.important, isFalse);
      expect((await db.select(db.attachment).get()).single.taskId, task.id);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('超过 25MB 不建任务并提示, 输入保留', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      final huge = Uint8List(TodoService.maxAttachmentBytes + 1);
      pumpHome(tester, readImage: () async => huge);
      await settle(tester);

      await tester.enterText(
          find.widgetWithText(TextField, '添加任务'), '草稿');
      await pressCmdV(tester);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(await db.select(db.attachment).get(), isEmpty);
      expect(find.textContaining('25MB'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, '添加任务'))
              .controller!
              .text,
          '草稿');

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('剪贴板仅文本时走原生粘贴不建任务', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      mockClipboardText('纯文本');
      await initHarness(tester);
      pumpHome(tester, readImage: () async => null);
      await settle(tester);

      await tester.tap(find.widgetWithText(TextField, '添加任务'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      expect(await db.select(db.task).get(), isEmpty);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, '添加任务'))
              .controller!
              .text,
          '纯文本');

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('详情页备注框粘贴挂当前任务附件', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String taskId;
      await tester.runAsync(() async {
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await pumpDetail(tester, taskId, readImage: () async => png);

      final notesField = find.widgetWithText(TextField, '添加备注');
      await tester.ensureVisible(notesField);
      await tester.tap(notesField);
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      final atts = await db.select(db.attachment).get();
      expect(atts.single.taskId, taskId);
      expect(atts.single.blobHash, pngHash);
      expect(find.text('图片已附加'), findsOneWidget);
      await tester.scrollUntilVisible(notesField, 200,
          scrollable: find
              .descendant(
                  of: find.byType(ListView), matching: find.byType(Scrollable))
              .first);
      await tester.pump();
      expect(
          tester.widget<TextField>(notesField).controller!.text, isEmpty);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('详情页标题框粘贴挂附件且标题不变', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String taskId;
      await tester.runAsync(() async {
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await pumpDetail(tester, taskId, readImage: () async => png);

      final titleField = find.widgetWithText(TextField, '任务甲');
      await tester.tap(titleField);
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      expect((await db.select(db.attachment).get()).single.taskId, taskId);
      expect(
          tester.widget<TextField>(titleField).controller!.text, '任务甲');

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('详情页粘贴超上限提示且不挂附件', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String taskId;
      await tester.runAsync(() async {
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await pumpDetail(tester, taskId,
          readImage: () async =>
              Uint8List(TodoService.maxAttachmentBytes + 1));

      final notesField = find.widgetWithText(TextField, '添加备注');
      await tester.ensureVisible(notesField);
      await tester.tap(notesField);
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      expect(await db.select(db.attachment).get(), isEmpty);
      expect(find.text('图片超过 25MB 上限'), findsOneWidget);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('步骤输入框不在图片粘贴范围内', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      mockClipboardText('步骤文本');
      await initHarness(tester);
      late String taskId;
      await tester.runAsync(() async {
        taskId = await service.addTask(
            listId: TodoService.defaultListId, title: '任务甲');
      });
      await pumpDetail(tester, taskId, readImage: () async => png);

      await tester.tap(find.widgetWithText(TextField, '添加步骤'));
      await tester.pump();
      await pressCmdV(tester);
      await settle(tester);

      expect(await db.select(db.attachment).get(), isEmpty);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, '添加步骤'))
              .controller!
              .text,
          '步骤文本');

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
