import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../data/db.dart';
import 'preview_popup.dart';

const double kImagePreviewMinWidth = 320;
const double kImagePreviewMinHeight = 240;
const double kImagePreviewViewportFraction = 0.8;
const double kImagePreviewFallbackWidth = 640;
const double kImagePreviewFallbackHeight = 480;

const MethodChannel previewNativeChannel = MethodChannel('todo/preview_window');
const WindowMethodChannel previewControlChannel = WindowMethodChannel(
  'todo/preview_control',
  mode: ChannelMode.unidirectional,
);

Size clampImagePreviewSize(Size size, Size viewport) {
  final minW = math.min(kImagePreviewMinWidth, viewport.width);
  final minH = math.min(kImagePreviewMinHeight, viewport.height);
  return Size(
    size.width.clamp(minW, math.max(minW, viewport.width)).toDouble(),
    size.height.clamp(minH, math.max(minH, viewport.height)).toDouble(),
  );
}

Future<Size> imagePreviewInitialSize(Uint8List bytes, Size viewport) async {
  double imageW = kImagePreviewFallbackWidth;
  double imageH = kImagePreviewFallbackHeight;
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    imageW = frame.image.width.toDouble();
    imageH = frame.image.height.toDouble();
    frame.image.dispose();
    codec.dispose();
  } catch (err) {
    logError('fail, 解析图片原始尺寸失败用默认窗口尺寸, size: ${bytes.length}, err: $err');
  }
  final maxW = math.max(1.0, viewport.width * kImagePreviewViewportFraction);
  final maxH = math.max(1.0, viewport.height * kImagePreviewViewportFraction);
  return clampImagePreviewSize(
    Size(
      imageW.clamp(math.min(kImagePreviewMinWidth, maxW), maxW),
      imageH.clamp(math.min(kImagePreviewMinHeight, maxH), maxH),
    ),
    viewport,
  );
}

abstract class ImagePreviewTransport {
  bool get isOpen;
  Future<void> open(
    Uint8List bytes,
    Size size,
    String title, {
    int index = 0,
    int total = 1,
  });
  Future<void> close();
}

class WebPreviewTransport implements ImagePreviewTransport {
  bool _navInstalled = false;

  @override
  bool get isOpen => webPreviewPopupOpen();

  @override
  Future<void> open(
    Uint8List bytes,
    Size size,
    String title, {
    int index = 0,
    int total = 1,
  }) async {
    openWebPreviewPopup(
      bytes,
      size.width.round(),
      size.height.round(),
      title,
      index: index,
      total: total,
    );
  }

  void installNavHandler(Future<void> Function(int dir) nav) {
    if (_navInstalled) {
      return;
    }
    _navInstalled = true;
    setWebPreviewNavHandler((dir) => unawaited(nav(dir)));
  }

  @override
  Future<void> close() async => closeWebPreviewPopup();
}

class NativePreviewTransport implements ImagePreviewTransport {
  WindowController? _controller;
  StreamSubscription<void>? _windowsSub;

  @override
  bool get isOpen => _controller != null;

  void _listenWindows() {
    _windowsSub ??= onWindowsChanged.listen((_) async {
      final current = _controller;
      if (current == null) {
        return;
      }
      final all = await WindowController.getAll();
      if (all.any((w) => w.windowId == current.windowId)) {
        return;
      }
      _controller = null;
    });
  }

  @override
  Future<void> open(
    Uint8List bytes,
    Size size,
    String title, {
    int index = 0,
    int total = 1,
  }) async {
    _listenWindows();
    final current = _controller;
    if (current != null) {
      try {
        await current.invokeMethod('todo-image', <String, dynamic>{
          'bytes': base64Encode(bytes),
          'title': title,
          'index': index,
          'total': total,
        });
        await current.show();
        return;
      } catch (err) {
        logError('fail, 替换预览窗内容失败重建, err: $err');
        _controller = null;
      }
    }
    final created = await WindowController.create(
      WindowConfiguration(
        arguments: jsonEncode(<String, dynamic>{
          'bytes': base64Encode(bytes),
          'title': title,
          'index': index,
          'total': total,
        }),
      ),
    );
    _controller = created;
    await previewNativeChannel.invokeMethod('configure', <String, dynamic>{
      'width': size.width.round(),
      'height': size.height.round(),
      'title': title,
    });
    await created.show();
  }

  @override
  Future<void> close() async {
    final current = _controller;
    if (current == null) {
      return;
    }
    _controller = null;
    try {
      await previewNativeChannel.invokeMethod('close');
    } catch (err) {
      logError('fail, 关闭预览窗原生通道失败, err: $err');
    }
  }
}

class ImagePreviewController {
  ImagePreviewController({ImagePreviewTransport Function()? transportFactory})
      : _transportFactory = transportFactory ?? _defaultTransport;

  final ImagePreviewTransport Function() _transportFactory;

  ImagePreviewTransport? _transport;
  Size? _memory;
  int _openSeq = 0;
  int _navSeq = 0;
  List<AttachmentRow> _gallery = [];
  int _index = 0;
  Future<Uint8List> Function(AttachmentRow row)? _loadBytes;
  bool _controlInstalled = false;

  static ImagePreviewTransport _defaultTransport() =>
      kIsWeb ? WebPreviewTransport() : NativePreviewTransport();

  ImagePreviewTransport get _transportOrNew => _transport ??= _transportFactory();

  bool get isOpen => _transport?.isOpen ?? false;

  void installControlChannel() {
    if (_controlInstalled || kIsWeb) {
      return;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        _controlInstalled = true;
        previewControlChannel.setMethodCallHandler((call) async {
          if (call.method == 'todo-close') {
            close();
          }
          if (call.method == 'todo-nav') {
            final args = (call.arguments as Map?) ?? const {};
            unawaited(nav((args['dir'] as int?) ?? 0));
          }
          return null;
        });
      default:
        break;
    }
  }

  Future<void> open(
    List<AttachmentRow> images,
    int initialIndex,
    Uint8List initialBytes,
    Size viewport, {
    required Future<Uint8List> Function(AttachmentRow row) loadBytes,
  }) async {
    if (images.isEmpty) {
      logInfo('skip, 画廊为空不打开预览窗');
      return;
    }
    final seq = ++_openSeq;
    _navSeq++;
    final size = _memory != null
        ? clampImagePreviewSize(_memory!, viewport)
        : await imagePreviewInitialSize(initialBytes, viewport);
    if (seq != _openSeq) {
      return;
    }
    _memory = size;
    _gallery = images;
    _loadBytes = loadBytes;
    _index = initialIndex.clamp(0, images.length - 1);
    final transport = _transportOrNew;
    if (transport is WebPreviewTransport) {
      transport.installNavHandler(nav);
    }
    await transport.open(
      initialBytes,
      size,
      images[_index].name,
      index: _index,
      total: images.length,
    );
  }

  Future<void> nav(int dir) async {
    if (!isOpen) {
      return;
    }
    final target = _index + dir;
    if (dir == 0 || target < 0 || target >= _gallery.length) {
      return;
    }
    final seq = ++_navSeq;
    final row = _gallery[target];
    final Uint8List bytes;
    try {
      bytes = await _loadBytes!(row);
    } catch (err) {
      logError('fail, 预览翻页取图失败保持当前图, attachment: ${row.id}, err: $err');
      return;
    }
    if (seq != _navSeq) {
      return;
    }
    final size = _memory;
    if (size == null) {
      return;
    }
    _index = target;
    await _transportOrNew.open(bytes, size, row.name,
        index: _index, total: _gallery.length);
  }

  void close() {
    if (!isOpen) {
      return;
    }
    unawaited(_transportOrNew.close());
  }

  void reset() {
    final transport = _transport;
    _transport = null;
    _gallery = [];
    _index = 0;
    _navSeq++;
    _openSeq++;
    if (transport != null && transport.isOpen) {
      unawaited(transport.close());
    }
  }
}

final ImagePreviewController imagePreview = ImagePreviewController();