import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
      createdAt: 1,
      updatedAt: 1,
      deleted: false,
      originDevice: 'dev-a',
    );

Future<Uint8List> bigPng(int w, int h) async {
  final decoded = Completer<ui.Image>();
  ui.decodeImageFromPixels(
      Uint8List(w * h * 4), w, h, ui.PixelFormat.rgba8888, decoded.complete);
  final image = await decoded.future;
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  return data.buffer.asUint8List();
}

class FakeTransport implements ImagePreviewTransport {
  final List<(Uint8List, Size, String, int, int)> opens = [];
  bool opened = false;
  int closeCount = 0;

  @override
  bool get isOpen => opened;

  @override
  Future<void> open(Uint8List bytes, Size size, String title,
      {int index = 0, int total = 1}) async {
    opens.add((bytes, size, title, index, total));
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

    testWidgets('首开尺寸按图片原始尺寸自适应并钳到 0.8 视口', (tester) async {
      late Uint8List big;
      await tester.runAsync(() async {
        big = await bigPng(2000, 1500);
      });
      late Size size;
      await tester.runAsync(() async {
        size = await imagePreviewInitialSize(big, viewport);
      });
      expect(size, const Size(1120, 720));
    });

    testWidgets('坏字节回退默认尺寸', (tester) async {
      late Size size;
      await tester.runAsync(() async {
        size = await imagePreviewInitialSize(
            Uint8List.fromList([1, 2, 3]), viewport);
      });
      expect(size,
          const Size(kImagePreviewFallbackWidth, kImagePreviewFallbackHeight));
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

    test('打开锚定画廊并记忆尺寸, 翻页越界不动', () async {
      await controller.open(images, 1, pngBytes, viewport, loadBytes: load);
      expect(transport.isOpen, isTrue);
      expect(transport.opens.single.$3, '二.png');
      expect(transport.opens.single.$4, 1);
      expect(transport.opens.single.$5, 3);
      final firstSize = transport.opens.single.$2;

      await controller.nav(-1);
      expect(transport.opens.last.$4, 0);
      expect(transport.opens.last.$2, firstSize);

      await controller.nav(-1);
      expect(transport.opens, hasLength(2));

      await controller.nav(1);
      expect(transport.opens.last.$4, 1);
      expect(fetched, ['a1', 'a2']);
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
  });
}