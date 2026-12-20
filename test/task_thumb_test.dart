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
import 'package:todo/state/app_state.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';
import 'package:todo/ui/home_page.dart';
import 'package:todo/ui/theme.dart';

import 'helpers/fake_backend.dart';

void main() {
  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );
  final pngHash = sha256.convert(pngBytes).toString();
  final png2Bytes = Uint8List.fromList([...pngBytes, 9]);
  final png2Hash = sha256.convert(png2Bytes).toString();

  group('首页任务卡图片缩略图', () {
    late AppDb db;
    late DriftSyncStore store;
    late SyncController controller;
    late AppState appState;
    late TodoService service;
    late String taskId;

    Future<void> initHarness(WidgetTester tester,
        {FakeBackend? backend}) async {
      db = AppDb(NativeDatabase.memory());
      store = DriftSyncStore(db);
      controller = SyncController(
          store: store,
          backendFactory: backend == null ? null : (_) => backend);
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
        taskId = await service.addTask(
            listId: TodoService.defaultListId,
            title: '带图任务',
            myDay: true);
        if (backend != null) {
          await controller.saveConfig(const SyncConfig(
              backend: 'webdav',
              webdavUrl: 'https://dav.example.com/todo/'));
        }
      });
    }

    Future<void> putRemoteImage(String id, String name, String hash,
        Uint8List bytes, int createdAt) async {
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: id,
        deleted: false,
        updatedAt: 100 + createdAt,
        deviceId: 'dev-b',
        payload: {
          'taskId': taskId,
          'name': name,
          'size': bytes.length,
          'blobHash': hash,
          'createdAt': createdAt,
          'sortKey': createdAt * 1024,
        },
      ));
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
        {VoidCallback? openImagePreview,
        QuickImageSaveFn? quickSave,
        WriteClipboardImageFn? copyImage,
        SaveAttachmentAsFn? saveFileAs}) {
      tester.pumpWidget(MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: HomePage(
            controller: controller,
            service: service,
            appState: appState,
            quickSave: quickSave,
            copyImage: copyImage,
            saveFileAs: saveFileAs,
            openImagePreview: openImagePreview),
      ));
    }

    testWidgets('配置同步自动只下载首图, 缩略图与张数角标, 星前位置, 点击开查看器',
        (tester) async {
      final backend = FakeBackend();
      backend.blobs[SyncLayout.blobKey(pngHash)] = pngBytes;
      backend.blobs[SyncLayout.blobKey(png2Hash)] = png2Bytes;
      await initHarness(tester, backend: backend);
      await putRemoteImage('img-1', 'a.png', pngHash, pngBytes, 1);
      await putRemoteImage('img-2', 'b.png', png2Hash, png2Bytes, 2);
      await putRemoteImage('file-1', 'note.txt', pngHash, pngBytes, 3);
      var previewOpened = 0;
      pumpHome(tester, openImagePreview: () => previewOpened++);
      await settle(tester);
      await settle(tester);

      final thumb = find.byKey(ValueKey('task-thumb-$taskId'));
      expect(thumb, findsOneWidget);
      expect(find.descendant(of: thumb, matching: find.byType(Image)),
          findsOneWidget);
      expect(
          find.descendant(of: thumb, matching: find.text('2')),
          findsOneWidget);
      expect(
          tester.getTopLeft(thumb).dx,
          lessThan(tester
              .getTopLeft(find.widgetWithIcon(IconButton, Icons.star_border))
              .dx));
      expect(backend.ops, contains('GETB ${SyncLayout.blobKey(pngHash)}'));
      expect(backend.ops,
          isNot(contains('GETB ${SyncLayout.blobKey(png2Hash)}')));

      await tester.tap(thumb);
      await settle(tester);
      expect(previewOpened, 1);

      await teardown(tester);
    });

    testWidgets('未配置同步不自动下载, 占位图标点击提示', (tester) async {
      await initHarness(tester);
      await putRemoteImage('img-1', 'a.png', pngHash, pngBytes, 1);
      pumpHome(tester);
      await settle(tester);
      await settle(tester);

      final thumb = find.byKey(ValueKey('task-thumb-$taskId'));
      expect(thumb, findsOneWidget);
      expect(
          find.descendant(
              of: thumb,
              matching: find.byIcon(Icons.cloud_download_outlined)),
          findsOneWidget);
      expect(
          find.descendant(of: thumb, matching: find.byType(Image)),
          findsNothing);

      await tester.tap(thumb);
      await settle(tester);
      expect(find.text('未配置同步，无法下载该附件'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('无图片附件的任务不渲染缩略图', (tester) async {
      await initHarness(tester);
      pumpHome(tester);
      await settle(tester);

      expect(find.byKey(ValueKey('task-thumb-$taskId')), findsNothing);

      await teardown(tester);
    });

    testWidgets('长按缩略图弹菜单不触发拖动, 安卓保存在复制前, 复制走注入缝',
        (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'a.png', bytes: pngBytes));
      final copied = <int>[];
      pumpHome(tester, copyImage: (bytes) async => copied.add(bytes.length));
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byKey(ValueKey('task-thumb-$taskId')));
      await tester.pumpAndSettle();
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('保存全部图片'), findsNothing);
      expect(
          tester.getTopLeft(find.text('保存')).dy,
          lessThan(tester.getTopLeft(find.text('复制')).dy));
      expect(
          tester.getTopLeft(find.text('复制')).dy,
          lessThan(tester.getTopLeft(find.text('另存为')).dy));

      await tester.tap(find.text('复制'));
      await settle(tester);
      await settle(tester);
      expect(copied, [pngBytes.length]);
      expect(find.text('图片已复制'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('保存走快速保存缝, 失败转另存为并记目录', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'a.png', bytes: pngBytes));
      final savedAs = <String>[];
      pumpHome(tester, quickSave: (b, name, {savedDir}) async => false,
          saveFileAs: (b, name) async {
        savedAs.add(name);
        return '/picked/$name';
      });
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byKey(ValueKey('task-thumb-$taskId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await settle(tester);
      await settle(tester);

      expect(savedAs, ['a.png']);
      expect(await store.meta('saveDir'), '/picked');
      expect(find.text('已保存'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('保存全部图片按显示顺序走缝', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() async {
        await service.addAttachment(
            taskId: taskId, name: 'a.png', bytes: pngBytes);
        await service.addAttachment(
            taskId: taskId, name: 'b.png', bytes: pngBytes);
      });
      final saved = <String>[];
      pumpHome(tester, quickSave: (b, name, {savedDir}) async {
        saved.add(name);
        return true;
      });
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byKey(ValueKey('task-thumb-$taskId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存全部图片'));
      await settle(tester);
      await settle(tester);

      expect(saved, ['a.png', 'b.png']);
      expect(find.text('已保存 2 张图片'), findsOneWidget);

      await teardown(tester);
    });

    testWidgets('删除先确认, 确认后缩略图消失', (tester) async {
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'a.png', bytes: pngBytes));
      pumpHome(tester);
      await settle(tester);
      await settle(tester);

      await tester.longPress(find.byKey(ValueKey('task-thumb-$taskId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除附件「a.png」？'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await settle(tester);
      await settle(tester);
      expect(find.byKey(ValueKey('task-thumb-$taskId')), findsNothing);

      await teardown(tester);
    });

    testWidgets('桌面右键缩略图弹菜单且复制第一, 另存为走缝', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await initHarness(tester);
      await tester.runAsync(() => service.addAttachment(
          taskId: taskId, name: 'a.png', bytes: pngBytes));
      final savedAs = <String>[];
      pumpHome(tester, saveFileAs: (b, name) async {
        savedAs.add(name);
        return '/picked/$name';
      });
      await settle(tester);
      await settle(tester);

      await tester.tap(find.byKey(ValueKey('task-thumb-$taskId')),
          buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(
          tester.getTopLeft(find.text('复制')).dy,
          lessThan(tester.getTopLeft(find.text('保存')).dy));

      await tester.tap(find.text('另存为'));
      await settle(tester);
      await settle(tester);
      expect(savedAs, ['a.png']);
      expect(await store.meta('saveDir'), '/picked');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      debugDefaultTargetPlatformOverride = null;
      await teardown(tester);
    });
  });
}