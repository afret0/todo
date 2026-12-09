import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/file_actions.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';
import 'package:todo/ui/task_detail_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/fake_backend.dart';
import 'helpers/memory_store.dart';

void main() {
  final bytes = Uint8List.fromList([1, 2, 3]);
  final hash = sha256.convert(bytes).toString();

  group('SyncController.ensureBlob', () {
    late MemorySyncStore store;
    late FakeBackend backend;
    late SyncController controller;

    setUp(() async {
      store = MemorySyncStore();
      backend = FakeBackend();
      controller = SyncController(
          store: store, backendFactory: (_) => backend);
      await controller.init();
    });

    tearDown(() {
      controller.dispose();
    });

    Future<void> configure() => controller.saveConfig(const SyncConfig(
        backend: 'webdav', webdavUrl: 'https://dav.example.com/todo/'));

    test('本地缓存命中不发请求', () async {
      await configure();
      await store.putBlob(hash, bytes);
      backend.ops.clear();

      expect(await controller.ensureBlob(hash), bytes);
      expect(backend.ops, isEmpty);
    });

    test('远端下载校验后落缓存, 未配置/缺失/校验不符报错', () async {
      await configure();
      backend.blobs[SyncLayout.blobKey(hash)] = bytes;

      expect(await controller.ensureBlob(hash), bytes);
      expect(await store.blobBytes(hash), bytes);
      expect(backend.ops, contains('GETB ${SyncLayout.blobKey(hash)}'));

      await expectLater(
          controller.ensureBlob('missing'), throwsStateError);

      backend.blobs[SyncLayout.blobKey('bad')] = bytes;
      await expectLater(controller.ensureBlob('bad'), throwsStateError);
      expect(await store.blobBytes('bad'), isNull);

      final bare = SyncController(store: MemorySyncStore());
      await bare.init();
      await expectLater(bare.ensureBlob(hash), throwsStateError);
      bare.dispose();
    });
  });

  group('任务详情附件 UI', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late TodoService service;
    late String taskId;

    Future<void> initHarness(WidgetTester tester,
        {FakeBackend? backend}) async {
      db = AppDb(NativeDatabase.memory());
      store = DriftSyncStore(db);
      controller = SyncController(
          store: store,
          backendFactory: backend == null ? null : (_) => backend);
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
        if (backend != null) {
          await controller.saveConfig(const SyncConfig(
              backend: 'webdav',
              webdavUrl: 'https://dav.example.com/todo/'));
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
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => db.close());
    }

    void pumpPage(WidgetTester tester,
        {PickAttachmentsFn? pickFiles,
        OpenAttachmentFn? openFile,
        SaveAttachmentAsFn? saveFileAs}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: TaskDetailPage(
          service: service,
          controller: controller,
          taskId: taskId,
          pickFiles: pickFiles,
          openFile: openFile,
          saveFileAs: saveFileAs,
        ),
      ));
    }

    testWidgets('添加附件出现文件行, 本地已缓存不显示待下载', (tester) async {
      await initHarness(tester);
      pumpPage(tester,
          pickFiles: () async =>
              [PickedAttachment(name: 'f.txt', bytes: bytes)]);
      await settle(tester);

      await tester.tap(find.text('添加附件'));
      await settle(tester);

      expect(find.text('f.txt'), findsOneWidget);
      expect(find.text('3 B'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.blobHash, hash);
      expect(atts.single.taskId, taskId);

      await teardown(tester);
    });

    testWidgets('未缓存附件点击按需下载并打开', (tester) async {
      final backend = FakeBackend();
      backend.blobs[SyncLayout.blobKey(hash)] = bytes;
      await initHarness(tester, backend: backend);
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: 'a-remote',
        deleted: false,
        updatedAt: 100,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': 'r.bin',
          'size': 3,
          'blobHash': hash,
          'createdAt': 1,
        },
      ));
      final opened = <(String, String)>[];
      pumpPage(tester, openFile: (b, name, h) async {
        expect(b, bytes);
        opened.add((name, h));
      });
      await settle(tester);

      expect(find.byIcon(Icons.cloud_download_outlined), findsOneWidget);
      await tester.tap(find.text('r.bin'));
      await settle(tester);

      expect(opened, [('r.bin', hash)]);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);

      await teardown(tester);
    });

    testWidgets('长按菜单另存为与删除', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'm.bin', bytes: bytes));
      final saved = <String>[];
      pumpPage(tester, saveFileAs: (b, name) async {
        expect(b, bytes);
        saved.add(name);
        return true;
      });
      await settle(tester);

      await tester.longPress(find.text('m.bin'));
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsOneWidget);
      expect(find.text('另存为'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      await tester.tap(find.text('另存为'));
      await settle(tester);
      expect(saved, ['m.bin']);
      expect(find.text('已保存'), findsOneWidget);

      await tester.longPress(find.text('m.bin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await settle(tester);

      expect(find.text('m.bin'), findsNothing);
      final rec = await store.record('attachment',
          (await db.select(db.attachment).get()).single.id);
      expect(rec!.deleted, isTrue);

      await teardown(tester);
    });

    testWidgets('未配置同步时点击下载给出提示', (tester) async {
      await initHarness(tester);
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: 'a-remote',
        deleted: false,
        updatedAt: 100,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': 'r.bin',
          'size': 3,
          'blobHash': hash,
          'createdAt': 1,
        },
      ));
      pumpPage(tester);
      await settle(tester);

      await tester.tap(find.text('r.bin'));
      await settle(tester);

      expect(find.text('未配置同步，无法下载该附件'), findsOneWidget);

      await teardown(tester);
    });
  });
}