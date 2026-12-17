import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/ui/task_detail_page.dart';
import 'package:todo/ui/theme.dart';

void main() {
  group('详情页超长编辑换行', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late TodoService service;
    late String taskId;

    Future<void> initHarness(WidgetTester tester) async {
      db = AppDb(NativeDatabase.memory());
      store = DriftSyncStore(db);
      controller = SyncController(store: store);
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
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
    }

    void pumpPage(WidgetTester tester) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: TaskDetailPage(
            service: service, controller: controller, taskId: taskId),
      ));
    }

    const longText = '这是一段特别特别长的任务标题文字内容';

    testWidgets('标题超长编辑自动换行增高, 失焦保存全文', (tester) async {
      await initHarness(tester);
      pumpPage(tester);
      await settle(tester);

      final titleField = find.byType(TextField).first;
      final before = tester.getSize(titleField).height;
      await tester.enterText(titleField, longText * 8);
      await tester.pump();
      expect(tester.getSize(titleField).height, greaterThan(before * 2));

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);
      final row = await (db.select(db.task)
            ..where((t) => t.id.equals(taskId)))
          .getSingle();
      expect(row.title, longText * 8);

      await teardown(tester);
    });

    testWidgets('步骤超长编辑自动换行增高, 失焦保存全文', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() async {
        await service.addStep(taskId, '步骤甲');
      });
      pumpPage(tester);
      await settle(tester);

      final stepField = find.byType(TextField).at(1);
      final before = tester.getSize(stepField).height;
      await tester.enterText(stepField, longText * 8);
      await tester.pump();
      expect(tester.getSize(stepField).height, greaterThan(before * 2));

      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pump();
      await settle(tester);
      final step = (await db.select(db.step).get())
          .firstWhere((s) => !s.deleted);
      expect(step.title, longText * 8);

      await teardown(tester);
    });

    testWidgets('任务字号独立缩放标题备注步骤', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      final app = AppState(store);
      await tester.runAsync(() async {
        await app.init();
        await app.setFontScale(125);
        await app.setTaskFontScale(140);
        await service.addStep(taskId, '步骤甲');
      });
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true, fontScale: 1.25),
        home: TaskDetailPage(
            service: service,
            controller: controller,
            taskId: taskId,
            appState: app),
      ));
      await settle(tester);

      final base = buildTodoTheme(dark: true).typography.englishLike;
      final titleField =
          tester.widget<TextField>(find.widgetWithText(TextField, '任务甲'));
      expect(titleField.style!.fontSize,
          closeTo(base.titleLarge!.fontSize! * 1.4, 0.01));

      double editableSize(Finder f) => tester
          .widget<EditableText>(
              find.descendant(of: f, matching: find.byType(EditableText)).first)
          .style
          .fontSize!;
      final notesField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '添加备注');
      expect(editableSize(notesField),
          closeTo(base.bodyLarge!.fontSize! * 1.4, 0.01));
      expect(editableSize(find.widgetWithText(TextField, '步骤甲')),
          closeTo(base.bodyLarge!.fontSize! * 1.4, 0.01));

      app.dispose();
      await teardown(tester);
    });

    testWidgets('子步骤草稿换行且回车仍提交', (tester) async {
      await initHarness(tester);
      late String rootId;
      await tester.runAsync(() async {
        rootId = await service.addStep(taskId, '父步骤');
      });
      pumpPage(tester);
      await settle(tester);

      await tester.tap(find.text('父步骤'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加子步骤'));
      await tester.pumpAndSettle();

      final draftField = find.descendant(
          of: find.byKey(const ValueKey('step-draft')),
          matching: find.byType(TextField));
      final field = tester.widget<TextField>(draftField);
      expect(field.maxLines, isNull);
      expect(field.textInputAction, TextInputAction.done);

      final before = tester.getSize(draftField).height;
      await tester.enterText(draftField, longText * 8);
      await tester.pump();
      expect(tester.getSize(draftField).height, greaterThan(before * 2));

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      final child = (await db.select(db.step).get())
          .firstWhere((s) => !s.deleted && s.title == longText * 8);
      expect(child.parentStepId, rootId);

      await teardown(tester);
    });
  });
}
