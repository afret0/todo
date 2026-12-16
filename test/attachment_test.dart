import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/file_actions.dart';
import 'package:todo/core/image_copy.dart';
import 'package:todo/core/quick_save.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';
import 'package:todo/ui/format.dart';
import 'package:todo/ui/task_detail_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/fake_backend.dart';
import 'helpers/memory_store.dart';

void main() {
  final bytes = Uint8List.fromList([1, 2, 3]);
  final hash = sha256.convert(bytes).toString();
  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );
  final pngHash = sha256.convert(pngBytes).toString();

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
        PickAttachmentsFn? pickImages,
        OpenAttachmentFn? openFile,
        SaveAttachmentAsFn? saveFileAs,
        QuickImageSaveFn? quickSave,
        WriteClipboardImageFn? copyImage,
        VoidCallback? openImagePreview}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: TaskDetailPage(
          service: service,
          controller: controller,
          taskId: taskId,
          pickFiles: pickFiles,
          pickImages: pickImages,
          openFile: openFile,
          saveFileAs: saveFileAs,
          quickSave: quickSave,
          copyImage: copyImage,
          openImagePreview: openImagePreview,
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

    testWidgets('移动端添加图片走相册选择出缩略图, 不走文件选择', (tester) async {
      await initHarness(tester);
      pumpPage(tester,
          pickFiles: () async => fail('添加图片不应走文件选择'),
          pickImages: () async =>
              [PickedAttachment(name: 'p.png', bytes: pngBytes)]);
      await settle(tester);

      expect(
          tester.getTopLeft(find.text('添加图片')).dy,
          lessThan(tester.getTopLeft(find.text('添加附件')).dy));
      await tester.ensureVisible(find.text('添加图片'));
      await tester.tap(find.text('添加图片'));
      await settle(tester);
      await settle(tester);

      expect(find.byType(Image), findsOneWidget);
      final atts = await db.select(db.attachment).get();
      expect(atts.single.blobHash, pngHash);
      expect(atts.single.name, 'p.png');

      await teardown(tester);
    });

    testWidgets('桌面端无添加图片入口, 仅添加附件', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      pumpPage(tester);
      await settle(tester);

      expect(find.text('添加图片'), findsNothing);
      expect(find.text('添加附件'), findsOneWidget);

      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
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
        return '/save-dir/$name';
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
      expect(await store.meta('saveDir'), '/save-dir');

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

    testWidgets('图片附件自动下载出缩略图, 点击开预览, 菜单复制保存', (tester) async {
      final backend = FakeBackend();
      backend.blobs[SyncLayout.blobKey(pngHash)] = pngBytes;
      await initHarness(tester, backend: backend);
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: 'a-img',
        deleted: false,
        updatedAt: 100,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': 'p.png',
          'size': pngBytes.length,
          'blobHash': pngHash,
          'createdAt': 1,
        },
      ));
      var previewOpened = 0;
      final copied = <Uint8List>[];
      final quickSaved = <(String, String?)>[];
      pumpPage(tester, openImagePreview: () => previewOpened++,
          copyImage: (b) async {
        copied.add(b);
      }, quickSave: (b, name, {savedDir}) async {
        quickSaved.add((name, savedDir));
        return true;
      });
      await settle(tester);
      await settle(tester);

      expect(backend.ops, contains('GETB ${SyncLayout.blobKey(pngHash)}'));
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
      expect(find.byType(Image), findsOneWidget);

      await tester.tap(find.byType(Image));
      await settle(tester);
      expect(previewOpened, 1);

      await tester.longPress(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('另存为'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('打开'), findsNothing);

      await tester.tap(find.text('复制'));
      await settle(tester);
      expect(copied.single, pngBytes);
      expect(find.text('图片已复制'), findsOneWidget);

      await tester.longPress(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await settle(tester);
      expect(quickSaved, [('p.png', null)]);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('已保存'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('图片快速保存失败转另存为并记目录', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'p.png', bytes: pngBytes));
      final savedAs = <String>[];
      pumpPage(tester, quickSave: (b, name, {savedDir}) async => false,
          saveFileAs: (b, name) async {
        savedAs.add(name);
        return '/picked/$name';
      });
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await settle(tester);

      expect(savedAs, ['p.png']);
      expect(await store.meta('saveDir'), '/picked');
      expect(find.text('已保存'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('保存全部图片含未缓存远端图, 失败继续存完提示失败数', (tester) async {
      final otherBytes = Uint8List.fromList([...pngBytes, 9]);
      final otherHash = sha256.convert(otherBytes).toString();
      final backend = FakeBackend();
      backend.blobs[SyncLayout.blobKey(pngHash)] = pngBytes;
      backend.blobs[SyncLayout.blobKey(otherHash)] = otherBytes;
      await initHarness(tester, backend: backend);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'a.png', bytes: pngBytes));
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: 'a-remote-img',
        deleted: false,
        updatedAt: 100,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': 'b.png',
          'size': otherBytes.length,
          'blobHash': otherHash,
          'createdAt': 2,
        },
      ));
      final quickSaved = <String>[];
      pumpPage(tester, quickSave: (b, name, {savedDir}) async {
        quickSaved.add(name);
        return name != 'b.png';
      });
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(
          tester.getTopLeft(find.text('复制')).dy,
          lessThan(tester.getTopLeft(find.text('保存')).dy));
      expect(
          tester.getTopLeft(find.text('保存')).dy,
          lessThan(tester.getTopLeft(find.text('保存全部图片')).dy));
      expect(
          tester.getTopLeft(find.text('保存全部图片')).dy,
          lessThan(tester.getTopLeft(find.text('另存为')).dy));
      expect(find.text('另存为'), findsOneWidget);

      await tester.tap(find.text('保存全部图片'));
      await settle(tester);
      await settle(tester);

      expect(quickSaved, ['b.png', 'a.png']);
      expect(backend.ops, contains('GETB ${SyncLayout.blobKey(otherHash)}'));
      expect(find.text('已保存 1 张，失败 1 张'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('单张图片菜单无保存全部图片', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'p.png', bytes: pngBytes));
      pumpPage(tester, quickSave: (b, name, {savedDir}) async => true);
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('保存全部图片'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await teardown(tester);
    });

    testWidgets('未配置同步图片不自动下载, 点击提示', (tester) async {
      await initHarness(tester);
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: 'a-img',
        deleted: false,
        updatedAt: 100,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': 'p.png',
          'size': pngBytes.length,
          'blobHash': pngHash,
          'createdAt': 1,
        },
      ));
      pumpPage(tester);
      await settle(tester);

      expect(find.byIcon(Icons.cloud_download_outlined), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      await tester.tap(find.text('p.png'));
      await settle(tester);
      expect(find.text('未配置同步，无法下载该附件'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('相册添加图片插到图片中第二位, 多图保持选择顺序', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'f1.txt', bytes: bytes);
        await service.addAttachment(
            taskId: taskId,
            name: 'a1.png',
            bytes: Uint8List.fromList([...pngBytes, 3]));
        await service.addAttachment(
            taskId: taskId,
            name: 'a2.png',
            bytes: Uint8List.fromList([...pngBytes, 4]));
        await service.addAttachment(
            taskId: taskId, name: 'f2.txt', bytes: bytes);
      });
      pumpPage(tester, pickImages: () async => [
            PickedAttachment(name: 'p1.png', bytes: pngBytes),
            PickedAttachment(
                name: 'p2.png', bytes: Uint8List.fromList([...pngBytes, 1])),
          ]);
      await settle(tester);

      await tester.ensureVisible(find.text('添加图片'));
      await tester.tap(find.text('添加图片'));
      await settle(tester);
      await settle(tester);

      late List<String> order;
      await tester.runAsync(() async {
        order = (await service.watchAttachments(taskId).first)
            .map((a) => a.name)
            .toList();
      });
      expect(order,
          ['f1.txt', 'a1.png', 'p1.png', 'p2.png', 'a2.png', 'f2.txt']);

      await teardown(tester);
    });

    testWidgets('图片组在添加步骤上方, 文件留在下方附件区', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'p.png', bytes: pngBytes);
        await service.addAttachment(
            taskId: taskId, name: 'f.txt', bytes: bytes);
      });
      pumpPage(tester);
      await settle(tester);
      await settle(tester);

      expect(
          tester.getBottomLeft(find.byType(Image)).dy,
          lessThan(tester
              .getTopLeft(find.widgetWithText(TextField, '添加步骤'))
              .dy));

      await tester.ensureVisible(find.text('f.txt'));
      await tester.pump();
      expect(
          tester.getTopLeft(find.text('f.txt')).dy,
          greaterThan(tester.getTopLeft(find.text('清单 · 任务')).dy));
      expect(tester.getTopLeft(find.text('f.txt')).dy,
          lessThan(tester.getTopLeft(find.text('添加附件')).dy));

      await teardown(tester);
    });

    testWidgets('图片拖到文件行不跨组排序', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      late String imgId;
      await tester.runAsync(() async {
        imgId = await service.addAttachment(
            taskId: taskId, name: 'p.png', bytes: pngBytes);
        await service.addAttachment(
            taskId: taskId, name: 'f.txt', bytes: bytes);
      });
      pumpPage(tester);
      await settle(tester);
      await settle(tester);

      final imgKey = ValueKey('attachment-$imgId');
      final handle = find.descendant(
          of: find.byKey(imgKey), matching: find.byIcon(Icons.drag_handle));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(imgKey)));
      await tester.pump();

      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveTo(tester.getCenter(find.text('f.txt')));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        order = (await service.watchAttachments(taskId).first)
            .map((a) => a.name)
            .toList();
      });
      expect(order, ['p.png', 'f.txt']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('页底显示创建日期在删除任务下方', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      pumpPage(tester);
      await settle(tester);

      late int createdAt;
      await tester.runAsync(() async {
        createdAt = (await (db.select(db.task)
                  ..where((t) => t.id.equals(taskId)))
                .getSingle())
            .createdAt;
      });
      final created = find.text('创建于 ${fmtDay(createdAt)}');
      await tester.ensureVisible(created);
      await tester.pump();
      expect(created, findsOneWidget);
      expect(tester.getTopLeft(created).dy,
          greaterThan(tester.getTopLeft(find.text('删除任务')).dy));

      await teardown(tester);
    });

    testWidgets('附件手柄拖动排序记住顺序', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String i3;
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'f1.txt', bytes: bytes);
        await service.addAttachment(
            taskId: taskId, name: 'f2.txt', bytes: bytes);
        i3 = await service.addAttachment(
            taskId: taskId, name: 'f3.txt', bytes: bytes);
      });
      pumpPage(tester);
      await settle(tester);

      final k3 = ValueKey('attachment-$i3');
      final handle = find.descendant(
          of: find.byKey(k3), matching: find.byIcon(Icons.drag_handle));
      expect(handle, findsOneWidget);
      Opacity handleOpacity() => tester.widget<Opacity>(
          find.ancestor(of: handle, matching: find.byType(Opacity)).first);
      expect(handleOpacity().opacity, 0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('f3.txt')));
      await tester.pump();
      expect(handleOpacity().opacity, 1);

      final handleCenter = tester.getCenter(handle);
      final rowHeight = tester.getRect(find.byKey(k3)).height;
      final drag = await tester.startGesture(handleCenter);
      await drag.moveTo(handleCenter - Offset(0, rowHeight * 0.75));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          order = (await service.watchAttachments(taskId).first)
              .map((a) => a.name)
              .toList();
          if (order.join(',') == 'f1.txt,f3.txt,f2.txt') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(order, ['f1.txt', 'f3.txt', 'f2.txt']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('图片卡手柄拖动排序', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      late String i2;
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'p1.png', bytes: pngBytes);
        i2 = await service.addAttachment(
            taskId: taskId,
            name: 'p2.png',
            bytes: Uint8List.fromList([...pngBytes, 1]));
        await service.addAttachment(
            taskId: taskId,
            name: 'p3.png',
            bytes: Uint8List.fromList([...pngBytes, 2]));
      });
      pumpPage(tester);
      await settle(tester);
      await settle(tester);
      expect(find.byType(Image), findsNWidgets(3));

      final k2 = ValueKey('attachment-$i2');
      final handle = find.descendant(
          of: find.byKey(k2), matching: find.byIcon(Icons.drag_handle));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(k2)));
      await tester.pump();

      final handleCenter = tester.getCenter(handle);
      final rowHeight = tester.getRect(find.byKey(k2)).height;
      final drag = await tester.startGesture(handleCenter);
      await drag.moveTo(handleCenter + Offset(0, rowHeight));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          order = (await service.watchAttachments(taskId).first)
              .map((a) => a.name)
              .toList();
          if (order.join(',') == 'p1.png,p3.png,p2.png') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(order, ['p1.png', 'p3.png', 'p2.png']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('桌面整张图片可直接拖动排序', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      late String i2;
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'p1.png', bytes: pngBytes);
        i2 = await service.addAttachment(
            taskId: taskId,
            name: 'p2.png',
            bytes: Uint8List.fromList([...pngBytes, 1]));
        await service.addAttachment(
            taskId: taskId,
            name: 'p3.png',
            bytes: Uint8List.fromList([...pngBytes, 2]));
      });
      pumpPage(tester);
      await settle(tester);
      await settle(tester);
      expect(find.byType(Image), findsNWidgets(3));

      final k2 = ValueKey('attachment-$i2');
      final body = tester.getCenter(find.descendant(
          of: find.byKey(k2), matching: find.byType(Image)));
      final rowHeight = tester.getRect(find.byKey(k2)).height;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: body);
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.down(body);
      await tester.pump();
      await mouse.moveTo(body + Offset(0, rowHeight));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          order = (await service.watchAttachments(taskId).first)
              .map((a) => a.name)
              .toList();
          if (order.join(',') == 'p1.png,p3.png,p2.png') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(order, ['p1.png', 'p3.png', 'p2.png']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('桌面整行文件可直接拖动排序', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String i2;
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'f1.txt', bytes: bytes);
        i2 = await service.addAttachment(
            taskId: taskId, name: 'f2.txt', bytes: bytes);
        await service.addAttachment(
            taskId: taskId, name: 'f3.txt', bytes: bytes);
      });
      pumpPage(tester);
      await settle(tester);

      final k2 = ValueKey('attachment-$i2');
      final body = tester.getCenter(find.descendant(
          of: find.byKey(k2), matching: find.text('f2.txt')));
      final rowHeight = tester.getRect(find.byKey(k2)).height;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: body);
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.down(body);
      await tester.pump();
      await mouse.moveTo(body + Offset(0, rowHeight));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          order = (await service.watchAttachments(taskId).first)
              .map((a) => a.name)
              .toList();
          if (order.join(',') == 'f1.txt,f3.txt,f2.txt') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(order, ['f1.txt', 'f3.txt', 'f2.txt']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('手柄按住超过长按时限仍可拖动不弹菜单', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      late String i3;
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'f1.txt', bytes: bytes);
        await service.addAttachment(
            taskId: taskId, name: 'f2.txt', bytes: bytes);
        i3 = await service.addAttachment(
            taskId: taskId, name: 'f3.txt', bytes: bytes);
      });
      pumpPage(tester);
      await settle(tester);

      final k3 = ValueKey('attachment-$i3');
      final handle = find.descendant(
          of: find.byKey(k3), matching: find.byIcon(Icons.drag_handle));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('f3.txt')));
      await tester.pump();

      final handleCenter = tester.getCenter(handle);
      final rowHeight = tester.getRect(find.byKey(k3)).height;
      final drag = await tester.startGesture(handleCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveTo(handleCenter - Offset(0, rowHeight * 0.75));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      late List<String> order;
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          order = (await service.watchAttachments(taskId).first)
              .map((a) => a.name)
              .toList();
          if (order.join(',') == 'f1.txt,f3.txt,f2.txt') {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(order, ['f1.txt', 'f3.txt', 'f2.txt']);
      expect(find.text('f3.txt'), findsOneWidget);
      expect(find.text('另存为'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('图片宽度足够并排换行, 窄屏单列', (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await initHarness(tester);
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'p1.png', bytes: pngBytes);
        await service.addAttachment(
            taskId: taskId,
            name: 'p2.png',
            bytes: Uint8List.fromList([...pngBytes, 1]));
        await service.addAttachment(
            taskId: taskId,
            name: 'p3.png',
            bytes: Uint8List.fromList([...pngBytes, 2]));
      });
      pumpPage(tester);
      await settle(tester);
      await settle(tester);
      expect(find.byType(Image), findsNWidgets(3));

      Offset imgTop(int i) => tester.getTopLeft(find.byType(Image).at(i));
      expect(imgTop(0).dy, imgTop(1).dy);
      expect(imgTop(1).dx, greaterThan(imgTop(0).dx));
      expect(imgTop(2).dy, greaterThan(imgTop(0).dy));
      expect(imgTop(2).dx, imgTop(0).dx);

      tester.view.physicalSize = const Size(420, 900);
      await tester.pump();
      await settle(tester);
      expect(imgTop(0).dx, imgTop(1).dx);
      expect(imgTop(1).dy, greaterThan(imgTop(0).dy));
      expect(imgTop(2).dy, greaterThan(imgTop(1).dy));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await teardown(tester);
    });

    testWidgets('保存全部图片按拖后显示顺序而非添加时间', (tester) async {
      final otherBytes = Uint8List.fromList([...pngBytes, 9]);
      final otherHash = sha256.convert(otherBytes).toString();
      final backend = FakeBackend();
      backend.blobs[SyncLayout.blobKey(pngHash)] = pngBytes;
      backend.blobs[SyncLayout.blobKey(otherHash)] = otherBytes;
      await initHarness(tester, backend: backend);
      await tester.runAsync(() async {
        final aId = await service.addAttachment(
            taskId: taskId, name: 'a.png', bytes: pngBytes);
        await store.upsert(SyncRecord(
          table: 'attachment',
          id: 'a-remote-img',
          deleted: false,
          updatedAt: 100,
          deviceId: 'dev-b',
          payload: {
            'taskId': taskId,
            'name': 'b.png',
            'size': otherBytes.length,
            'blobHash': otherHash,
            'createdAt': 2,
          },
        ));
        final atts = await service.watchAttachments(taskId).first;
        await service.moveAttachment(
            atts.firstWhere((x) => x.id == aId),
            null,
            atts.firstWhere((x) => x.id == 'a-remote-img'));
      });
      final quickSaved = <String>[];
      pumpPage(tester, quickSave: (b, name, {savedDir}) async {
        quickSaved.add(name);
        return true;
      });
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byType(Image).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存全部图片'));
      await settle(tester);
      await settle(tester);

      expect(quickSaved, ['a.png', 'b.png']);
      expect(find.text('已保存 2 张图片'), findsOneWidget);

      await teardown(tester);
    });
  });

  group('任务详情子步骤 UI', () {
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

    testWidgets('右键步骤添加子步骤, 回车提交挂父级, 空题失焦即删', (tester) async {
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

      final draft = find.byKey(const ValueKey('step-draft'));
      expect(draft, findsOneWidget);
      await tester.enterText(
          find.descendant(of: draft, matching: find.byType(TextField)),
          '子步骤甲');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      expect(find.text('子步骤甲'), findsOneWidget);
      final child = (await db.select(db.step).get())
          .firstWhere((s) => s.title == '子步骤甲');
      expect(child.parentStepId, rootId);
      expect(tester.getTopLeft(find.text('子步骤甲')).dx,
          greaterThan(tester.getTopLeft(find.text('父步骤')).dx));

      await tester.tap(find.text('父步骤'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加子步骤'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('step-draft')), findsOneWidget);

      await tester.tap(find.text('父步骤'));
      await settle(tester);
      expect(find.byKey(const ValueKey('step-draft')), findsNothing);
      expect(
          (await db.select(db.step).get())
              .where((s) => !s.deleted)
              .length,
          2);

      await teardown(tester);
    });

    testWidgets('第三级步骤右键菜单无添加子步骤', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() async {
        final s1 = await service.addStep(taskId, '一级');
        final s2 = await service.addStep(taskId, '二级', parentStepId: s1);
        await service.addStep(taskId, '三级', parentStepId: s2);
      });
      pumpPage(tester);
      await settle(tester);

      await tester.tap(find.text('三级'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('添加子步骤'), findsNothing);
      expect(find.text('删除'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await teardown(tester);
    });
  });
}