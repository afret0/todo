import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/ui/image_gallery_page.dart';
import 'package:todo/ui/image_preview_controller.dart';
import 'package:todo/ui/image_viewer.dart';

final Uint8List pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const Size viewport = Size(1400, 900);

AttachmentRow row(String id, String name) => AttachmentRow(
      id: id,
      taskId: 't1',
      name: name,
      size: pngBytes.length,
      blobHash: 'h-$id',
      sortKey: 0,
      createdAt: 1,
      updatedAt: 1,
      deleted: false,
      originDevice: 'dev-a',
    );

class FakeTransport implements ImagePreviewTransport {
  final List<(Uint8List, Size, String, int, int)> opens = [];
  bool opened = false;
  int closeCount = 0;
  PreviewBounds? lastRestore;

  @override
  bool get isOpen => opened;

  @override
  void installActionHandler(
      Future<String?> Function(String action) handler) {}

  @override
  Future<void> open(Uint8List bytes, Size size, String title,
      {int index = 0, int total = 1, PreviewBounds? restore}) async {
    opens.add((bytes, size, title, index, total));
    lastRestore = restore;
    opened = true;
  }

  @override
  Future<void> close() async {
    opened = false;
    closeCount++;
  }
}

void main() {
  group('预览窗尺寸', () {
    test('尺寸钳制: 保底最小与视口上限', () {
      expect(
        clampImagePreviewSize(const Size(1000, 800), const Size(800, 600)),
        const Size(800, 600),
      );
      expect(
        clampImagePreviewSize(const Size(10, 10), viewport),
        const Size(kImagePreviewMinWidth, kImagePreviewMinHeight),
      );
    });

    test('默认尺寸 = 主窗口 3/4', () {
      expect(imagePreviewDefaultSize(viewport), const Size(1050, 675));
    });

    test('3/4 低于保底下限钳到最小, 极小视口取整个视口', () {
      expect(
        imagePreviewDefaultSize(const Size(400, 300)),
        const Size(kImagePreviewMinWidth, kImagePreviewMinHeight),
      );
      expect(
        imagePreviewDefaultSize(const Size(200, 100)),
        const Size(200, 100),
      );
    });
  });

  group('ImagePreviewController', () {
    late FakeTransport transport;
    late ImagePreviewController controller;
    final images = [row('a1', '一.png'), row('a2', '二.png'), row('a3', '三.png')];
    final fetched = <String>[];

    setUp(() {
      transport = FakeTransport();
      controller =
          ImagePreviewController(transportFactory: () => transport);
      fetched.clear();
    });

    Future<Uint8List> load(AttachmentRow r) async {
      fetched.add(r.id);
      if (r.id == 'a3') {
        throw StateError('boom');
      }
      return pngBytes;
    }

    test('打开锚定画廊, 默认尺寸主窗 3/4, 翻页沿用, 越界不动', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      expect(transport.isOpen, isTrue);
      expect(transport.opens.single.$3, '二.png');
      expect(transport.opens.single.$4, 1);
      expect(transport.opens.single.$5, 3);
      final firstSize = transport.opens.single.$2;
      expect(firstSize, const Size(1050, 675));

      await controller.nav(-1);
      expect(transport.opens.last.$4, 0);
      expect(transport.opens.last.$2, firstSize);

      await controller.nav(-1);
      expect(transport.opens, hasLength(2));

      await controller.nav(1);
      expect(transport.opens.last.$4, 1);
      expect(fetched, ['a1', 'a2']);
    });

    test('再次打开按当前主窗视口重算 3/4, 主窗缩小后跟随', () async {
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens.last.$2, const Size(1050, 675));
      await controller.open(images, 0, pngBytes, const Size(800, 600),
          loadBytes: load);
      expect(transport.opens.last.$2, const Size(600, 450));
    });

    test('翻页取图失败保持当前图', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      await controller.nav(1);
      expect(transport.opens, hasLength(1));
      await controller.nav(-1);
      expect(transport.opens.last.$4, 0);
    });

    test('关闭后不再翻页, reset 关窗', () async {
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      controller.close();
      expect(transport.isOpen, isFalse);
      await controller.nav(1);
      expect(transport.opens, hasLength(1));

      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      controller.reset();
      expect(controller.isOpen, isFalse);
      expect(transport.closeCount, 2);
    });

    test('空画廊不打开', () async {
      await controller.open([], 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens, isEmpty);
      expect(controller.isOpen, isFalse);
    });
  });

  group('预览窗位置尺寸记忆', () {
    late FakeTransport transport;
    late ImagePreviewController controller;
    final images = [row('a1', '一.png')];
    final writes = <(String, String)>[];
    String? saved;

    setUp(() {
      transport = FakeTransport();
      controller = ImagePreviewController(transportFactory: () => transport);
      writes.clear();
      saved = null;
    });

    Future<Uint8List> load(AttachmentRow r) async => pngBytes;

    test('decode 合法往返, 脏数据/缺字段/低于最小回 null', () {
      const bounds =
          PreviewBounds(x: 100, y: 200, width: 800, height: 600);
      final decoded = PreviewBounds.decode(bounds.encode());
      expect(decoded, isNotNull);
      expect(decoded!.x, 100);
      expect(decoded.y, 200);
      expect(decoded.size, const Size(800, 600));
      expect(PreviewBounds.decode(null), isNull);
      expect(PreviewBounds.decode(''), isNull);
      expect(PreviewBounds.decode('{bad'), isNull);
      expect(PreviewBounds.decode('{"x":0,"y":0,"width":800}'), isNull);
      expect(
          PreviewBounds.decode(
              '{"x":0,"y":0,"width":${kImagePreviewMinWidth - 1},"height":600}'),
          isNull);
      expect(
          PreviewBounds.decode(
              '{"x":"a","y":0,"width":800,"height":600}'),
          isNull);
    });

    test('有已存位置尺寸: 打开按已存恢复并传给传输层', () async {
      saved = const PreviewBounds(x: 30, y: 40, width: 900, height: 700)
          .encode();
      controller.installBoundsMemory(
          read: (key) async => key == previewBoundsKey ? saved : null,
          write: (key, value) async => writes.add((key, value)));
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens.single.$2, const Size(900, 700));
      expect(transport.lastRestore, isNotNull);
      expect(transport.lastRestore!.x, 30);
      expect(transport.lastRestore!.y, 40);
    });

    test('无已存或已存非法: 回默认 3/4 居中不传位置', () async {
      controller.installBoundsMemory(
          read: (key) async => saved,
          write: (key, value) async => writes.add((key, value)));
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens.single.$2, const Size(1050, 675));
      expect(transport.lastRestore, isNull);

      saved = '{bad';
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens.last.$2, const Size(1050, 675));
      expect(transport.lastRestore, isNull);
    });

    test('读记忆抛错回默认不影响打开', () async {
      controller.installBoundsMemory(
          read: (key) async => throw StateError('boom'),
          write: (key, value) async => writes.add((key, value)));
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.isOpen, isTrue);
      expect(transport.lastRestore, isNull);
    });

    test('reset 清记忆钩子, 再打开回默认', () async {
      saved = const PreviewBounds(x: 30, y: 40, width: 900, height: 700)
          .encode();
      controller.installBoundsMemory(
          read: (key) async => saved,
          write: (key, value) async => writes.add((key, value)));
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      controller.reset();
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(transport.opens.last.$2, const Size(1050, 675));
      expect(transport.lastRestore, isNull);
    });

    test('原生 bounds 上报落库, 同值去重, 新值覆盖', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final previous = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        controller.installBoundsMemory(
            read: (key) async => saved,
            write: (key, value) async => writes.add((key, value)));
        Future<void> push(double x) =>
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .handlePlatformMessage(
                    previewNativeChannel.name,
                    const StandardMethodCodec().encodeMethodCall(MethodCall(
                        'bounds',
                        <String, Object>{
                          'x': x,
                          'y': 40,
                          'width': 900,
                          'height': 700,
                        })),
                    (_) {});
        await push(30);
        await Future<void>.delayed(Duration.zero);
        expect(writes, hasLength(1));
        expect(writes.single.$1, previewBoundsKey);
        expect(PreviewBounds.decode(writes.single.$2)!.x, 30);

        await push(30);
        await Future<void>.delayed(Duration.zero);
        expect(writes, hasLength(1));

        await push(55);
        await Future<void>.delayed(Duration.zero);
        expect(writes, hasLength(2));
        expect(PreviewBounds.decode(writes.last.$2)!.x, 55);
      } finally {
        debugDefaultTargetPlatformOverride = previous;
      }
    });
  });

  group('ImagePreviewView', () {
    testWidgets('Esc 关闭, 左右键翻页, 计数与按钮', (tester) async {
      var closed = 0;
      final navs = <int>[];
      await tester.pumpWidget(MaterialApp(
        home: ImagePreviewView(
          bytes: pngBytes,
          onClose: () => closed++,
          index: 0,
          total: 2,
          onNav: navs.add,
        ),
      ));
      await tester.pump();

      expect(find.text('1/2'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).maxScale,
          5);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(navs, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(navs, [1]);

      await tester.tap(find.byIcon(Icons.chevron_right));
      expect(navs, [1, 1]);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(closed, 1);
    });

    testWidgets('单图无翻页件', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: ImagePreviewView(bytes: pngBytes, onClose: () {}),
      ));
      await tester.pump();
      expect(find.byIcon(Icons.chevron_left), findsNothing);
      expect(find.text('1/1'), findsNothing);
    });

    testWidgets('右键菜单全套, 动作转发并按返回文案弹提示', (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ImagePreviewView(
            bytes: pngBytes,
            onClose: () {},
            index: 0,
            total: 2,
            onNav: (_) {},
            onMenuAction: (action) async {
              actions.add(action);
              return '图片已复制';
            },
          ),
        ),
      ));
      await tester.pump();

      await tester.tap(find.byType(InteractiveViewer),
          buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('保存全部图片'), findsOneWidget);
      expect(find.text('另存为'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(actions, ['copy']);
      expect(find.text('图片已复制'), findsOneWidget);
    });

    testWidgets('单图菜单无保存全部, 未装动作钩子右键不出菜单', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ImagePreviewView(
            bytes: pngBytes,
            onClose: () {},
            onMenuAction: (_) async => null,
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byType(InteractiveViewer),
          buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('保存全部图片'), findsNothing);
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: ImagePreviewView(bytes: pngBytes, onClose: () {}),
      ));
      await tester.pump();
      await tester.tap(find.byType(InteractiveViewer),
          buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsNothing);
    });
  });

  group('ImageGalleryPage', () {
    testWidgets('画廊翻页按需取字节并更新计数', (tester) async {
      final images = [row('a1', '一.png'), row('a2', '二.png')];
      final fetched = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: ImageGalleryPage(
          images: images,
          initialIndex: 0,
          loadBytes: (r) async {
            fetched.add(r.id);
            return pngBytes;
          },
        ),
      ));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('1/2'), findsOneWidget);
      expect(fetched, ['a1']);

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      expect(fetched, ['a1', 'a2']);
    });

    testWidgets('取字节失败显示加载失败占位', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: ImageGalleryPage(
          images: [row('a1', '一.png')],
          initialIndex: 0,
          loadBytes: (r) async => throw StateError('boom'),
        ),
      ));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('[图片加载失败]'), findsOneWidget);
    });

    testWidgets('长按出菜单, 复制与保存走注入钩子并弹提示', (tester) async {
      final copied = <int>[];
      final saved = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: ImageGalleryPage(
          images: [row('a1', '一.png'), row('a2', '二.png')],
          initialIndex: 0,
          loadBytes: (r) async => pngBytes,
          copyImage: (bytes) async => copied.add(bytes.length),
          quickSave: (bytes, name, {savedDir}) async {
            saved.add(name);
            return true;
          },
        ),
      ));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      await tester.longPress(find.byType(PageView));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('保存全部图片'), findsOneWidget);
      expect(find.text('另存为'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      expect(
          tester.getTopLeft(find.text('保存')).dy,
          lessThan(tester.getTopLeft(find.text('复制')).dy));

      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(copied, [pngBytes.length]);
      expect(find.text('图片已复制'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.longPress(find.byType(PageView));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存全部图片'));
      await tester.pumpAndSettle();
      expect(saved, ['一.png', '二.png']);
      expect(find.text('已保存 2 张图片'), findsOneWidget);
    });

    testWidgets('删除确认后移出画廊, 删空自动返回', (tester) async {
      final deleted = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ImageGalleryPage(
                      images: [row('a1', '一.png'), row('a2', '二.png')],
                      initialIndex: 0,
                      loadBytes: (r) async => pngBytes,
                      deleteImage: (r) async => deleted.add(r.id),
                    ),
                  ),
                ),
                child: const Text('打开画廊'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开画廊'));
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('1/2'), findsOneWidget);

      await tester.longPress(find.byType(PageView));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除附件「一.png」？'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(deleted, ['a1']);
      expect(find.byType(ImageGalleryPage), findsOneWidget);

      await tester.longPress(find.byType(PageView));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(deleted, ['a1', 'a2']);
      expect(find.byType(ImageGalleryPage), findsNothing);
    });
  });

  group('预览菜单动作', () {
    late FakeTransport transport;
    late ImagePreviewController controller;
    final images = [
      row('a1', '一.png'),
      row('a2', '二.png'),
      row('a3', '三.png')
    ];
    final deleted = <String>[];
    final saved = <String>[];
    final copied = <int>[];
    final savedAs = <String>[];
    String? savedDir;
    var quickSaveOk = true;

    setUp(() {
      transport = FakeTransport();
      controller =
          ImagePreviewController(transportFactory: () => transport);
      deleted.clear();
      saved.clear();
      copied.clear();
      savedAs.clear();
      savedDir = null;
      quickSaveOk = true;
      controller.installMenuActions(
        deleteImage: (r) async => deleted.add(r.id),
        read: (key) async => key == 'saveDir' ? savedDir : null,
        write: (key, value) async {
          if (key == 'saveDir') {
            savedDir = value;
          }
        },
        quickSave: (bytes, name, {savedDir}) async {
          saved.add(name);
          return quickSaveOk;
        },
        copyImage: (bytes) async => copied.add(bytes.length),
        saveFileAs: (bytes, name) async {
          savedAs.add(name);
          return '/tmp/pics/$name';
        },
      );
    });

    Future<Uint8List> load(AttachmentRow r) async => pngBytes;

    test('复制/保存/另存为走注入钩子, 另存为记父目录', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      expect(await controller.handleMenuAction('copy'), '图片已复制');
      expect(copied, [pngBytes.length]);
      expect(await controller.handleMenuAction('quickSave'), '已保存');
      expect(saved, ['二.png']);
      expect(await controller.handleMenuAction('save'), '已保存');
      expect(savedAs, ['二.png']);
      expect(savedDir, '/tmp/pics');
    });

    test('保存全部图片按画廊序逐张保存汇总', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      expect(await controller.handleMenuAction('quickSaveAll'), '已保存 3 张图片');
      expect(saved, ['一.png', '二.png', '三.png']);
    });

    test('快速保存失败转另存为', () async {
      quickSaveOk = false;
      await controller.open(images, 0, pngBytes, viewport, loadBytes: load);
      expect(await controller.handleMenuAction('quickSave'), '已保存');
      expect(savedAs, ['一.png']);
    });

    test('删除当前图推下一张, 删尾图回退, 删空关窗', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      expect(await controller.handleMenuAction('delete'), isNull);
      expect(deleted, ['a2']);
      expect(transport.opens.last.$3, '三.png');
      expect(transport.opens.last.$4, 1);
      expect(transport.opens.last.$5, 2);

      await controller.handleMenuAction('delete');
      expect(deleted, ['a2', 'a3']);
      expect(transport.opens.last.$3, '一.png');
      expect(transport.opens.last.$4, 0);
      expect(transport.opens.last.$5, 1);

      await controller.handleMenuAction('delete');
      expect(deleted, ['a2', 'a3', 'a1']);
      expect(transport.isOpen, isFalse);
    });

    test('未打开或未知动作返回 null, 取字节失败提示下载失败', () async {
      expect(await controller.handleMenuAction('copy'), isNull);
      await controller.open(images, 0, pngBytes, viewport,
          loadBytes: (r) async => throw StateError('boom'));
      expect(await controller.handleMenuAction('copy'), '图片下载失败');
      expect(await controller.handleMenuAction('bogus'), isNull);
      expect(copied, isEmpty);
    });
  });
}