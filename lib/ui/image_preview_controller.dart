import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../data/db.dart';
import 'preview_popup.dart';

const double kImagePreviewMinWidth = 320;
const double kImagePreviewMinHeight = 240;
const double kImagePreviewDefaultFraction = 0.75;
const String previewBoundsKey = 'uiPreviewBounds';

typedef PreviewMetaRead = Future<String?> Function(String key);
typedef PreviewMetaWrite = Future<void> Function(String key, String value);

class PreviewBounds {
  const PreviewBounds({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  Size get size => Size(width, height);

  static double? _finiteNum(Object? value) =>
      value is num ? value.toDouble() : null;

  static PreviewBounds? fromMap(Map? map) {
    if (map == null) return null;
    final x = _finiteNum(map['x']);
    final y = _finiteNum(map['y']);
    final width = _finiteNum(map['width']);
    final height = _finiteNum(map['height']);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        !x.isFinite ||
        !y.isFinite ||
        !width.isFinite ||
        !height.isFinite ||
        width < kImagePreviewMinWidth ||
        height < kImagePreviewMinHeight) {
      return null;
    }
    return PreviewBounds(x: x, y: y, width: width, height: height);
  }

  static PreviewBounds? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    Object? parsed;
    try {
      parsed = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (parsed is! Map<String, dynamic>) return null;
    return fromMap(parsed);
  }

  String encode() =>
      jsonEncode({'x': x, 'y': y, 'width': width, 'height': height});
}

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

Size imagePreviewDefaultSize(Size viewport) {
  return clampImagePreviewSize(
    Size(
      viewport.width * kImagePreviewDefaultFraction,
      viewport.height * kImagePreviewDefaultFraction,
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
    PreviewBounds? restore,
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
    PreviewBounds? restore,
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
    PreviewBounds? restore,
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
      if (restore != null) 'x': restore.x.round(),
      if (restore != null) 'y': restore.y.round(),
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
  int _navSeq = 0;
  List<AttachmentRow> _gallery = [];
  int _index = 0;
  Future<Uint8List> Function(AttachmentRow row)? _loadBytes;
  bool _controlInstalled = false;
  bool _boundsHandlerInstalled = false;
  PreviewMetaRead? _readMeta;
  PreviewMetaWrite? _writeMeta;
  String? _lastSavedBounds;
  bool _savingBounds = false;
  String? _pendingBounds;

  static ImagePreviewTransport _defaultTransport() =>
      kIsWeb ? WebPreviewTransport() : NativePreviewTransport();

  ImagePreviewTransport get _transportOrNew => _transport ??= _transportFactory();

  bool get isOpen => _transport?.isOpen ?? false;

  void installBoundsMemory({
    required PreviewMetaRead read,
    required PreviewMetaWrite write,
  }) {
    _readMeta = read;
    _writeMeta = write;
    if (_boundsHandlerInstalled || kIsWeb) {
      return;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        _boundsHandlerInstalled = true;
        previewNativeChannel.setMethodCallHandler((call) async {
          if (call.method == 'bounds') {
            await _saveBounds(PreviewBounds.fromMap(call.arguments as Map?));
          }
          return null;
        });
      default:
        break;
    }
  }

  Future<void> _saveBounds(PreviewBounds? bounds) async {
    final write = _writeMeta;
    if (bounds == null || write == null) {
      return;
    }
    final encoded = bounds.encode();
    if (encoded == _lastSavedBounds || encoded == _pendingBounds) {
      return;
    }
    if (_savingBounds) {
      _pendingBounds = encoded;
      return;
    }
    _savingBounds = true;
    try {
      await write(previewBoundsKey, encoded);
      _lastSavedBounds = encoded;
    } catch (err) {
      logError('fail, 写预览窗尺寸位置失败, bounds: $encoded, err: $err');
    } finally {
      _savingBounds = false;
    }
    final pending = _pendingBounds;
    _pendingBounds = null;
    if (pending != null && pending != _lastSavedBounds) {
      await _saveBounds(PreviewBounds.decode(pending));
    }
  }

  Future<PreviewBounds?> _restoreBounds() async {
    final read = _readMeta;
    if (read == null) {
      return null;
    }
    try {
      final raw = await read(previewBoundsKey);
      final bounds = PreviewBounds.decode(raw);
      if (raw != null && raw.isNotEmpty && bounds == null) {
        logInfo('skip, 已存预览窗尺寸位置非法回默认, raw: $raw');
      }
      return bounds;
    } catch (err) {
      logError('fail, 读预览窗尺寸位置失败回默认, err: $err');
      return null;
    }
  }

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
    final seq = ++_navSeq;
    final restore = await _restoreBounds();
    if (seq != _navSeq) {
      return;
    }
    final size = restore?.size ?? imagePreviewDefaultSize(viewport);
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
      restore: restore,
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
    _readMeta = null;
    _writeMeta = null;
    _lastSavedBounds = null;
    _pendingBounds = null;
    if (transport != null && transport.isOpen) {
      unawaited(transport.close());
    }
  }
}

final ImagePreviewController imagePreview = ImagePreviewController();