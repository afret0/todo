import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../core/file_actions.dart';
import '../core/image_copy.dart';
import '../core/quick_save.dart';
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
const WindowMethodChannel previewActionChannel =
    WindowMethodChannel('todo/preview_action');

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
  void installActionHandler(Future<String?> Function(String action) handler) {}
  Future<void> close();
}

class WebPreviewTransport implements ImagePreviewTransport {
  bool _navInstalled = false;
  Future<String?> Function(String action)? _actionHandler;

  @override
  bool get isOpen => webPreviewPopupOpen();

  @override
  void installActionHandler(Future<String?> Function(String action) handler) {
    _actionHandler = handler;
    setWebPreviewActionHandler((action) {
      final h = _actionHandler;
      if (h == null) {
        webPreviewActionDone('');
        return;
      }
      unawaited(h(action).then((msg) => webPreviewActionDone(msg ?? '')));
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

  @override
  void installActionHandler(
      Future<String?> Function(String action) handler) {}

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
  Future<void> Function(AttachmentRow row)? _deleteImage;
  QuickImageSaveFn? _quickSave;
  WriteClipboardImageFn? _copyImage;
  SaveAttachmentAsFn? _saveFileAs;
  bool _menuActing = false;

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

  void installMenuActions({
    required Future<void> Function(AttachmentRow row) deleteImage,
    PreviewMetaRead? read,
    PreviewMetaWrite? write,
    QuickImageSaveFn? quickSave,
    WriteClipboardImageFn? copyImage,
    SaveAttachmentAsFn? saveFileAs,
  }) {
    _deleteImage = deleteImage;
    _quickSave = quickSave;
    _copyImage = copyImage;
    _saveFileAs = saveFileAs;
    _readMeta ??= read;
    _writeMeta ??= write;
    if (kIsWeb) {
      return;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        unawaited(previewActionChannel.setMethodCallHandler((call) async {
          if (call.method != 'todo-menu') {
            return null;
          }
          final args = (call.arguments as Map?) ?? const {};
          final action = args['action'] as String? ?? '';
          final message = await handleMenuAction(action);
          return <String, Object?>{'message': message};
        }));
      default:
        break;
    }
  }

  Future<String?> handleMenuAction(String action) async {
    if (!isOpen || _gallery.isEmpty || _menuActing) {
      logInfo('skip, 预览菜单动作忽略, action: $action, open: $isOpen, '
          'count: ${_gallery.length}, acting: $_menuActing');
      return null;
    }
    _menuActing = true;
    try {
      final row = _gallery[_index];
      switch (action) {
        case 'copy':
          return await _copyCurrent(row);
        case 'quickSave':
          return await _quickSaveCurrent(row);
        case 'quickSaveAll':
          return await _quickSaveAll();
        case 'save':
          return await _saveCurrentAs(row);
        case 'delete':
          return await _deleteCurrent(row);
        default:
          logInfo('skip, 未知预览菜单动作, action: $action');
          return null;
      }
    } finally {
      _menuActing = false;
    }
  }

  Future<Uint8List?> _actionBytes(AttachmentRow row) async {
    try {
      return await _loadBytes!(row);
    } catch (err) {
      logError('fail, 预览菜单取图片字节失败, name: ${row.name}, err: $err');
      return null;
    }
  }

  Future<String?> _copyCurrent(AttachmentRow row) async {
    final bytes = await _actionBytes(row);
    if (bytes == null) {
      return '图片下载失败';
    }
    try {
      await (_copyImage ?? writeClipboardImage)(bytes);
      return '图片已复制';
    } catch (err) {
      logError('fail, 图片复制失败, name: ${row.name}, size: ${bytes.length}, err: $err');
      return '图片复制失败';
    }
  }

  Future<String?> _quickSaveCurrent(AttachmentRow row) async {
    final bytes = await _actionBytes(row);
    if (bytes == null) {
      return '图片下载失败';
    }
    try {
      final savedDir = await _readMeta?.call('saveDir');
      final saved = await (_quickSave ?? quickSaveImage)(bytes, row.name,
          savedDir: savedDir);
      if (saved) {
        return '已保存';
      }
    } catch (err) {
      logError('fail, 图片快速保存失败转另存为, name: ${row.name}, err: $err');
    }
    return _saveCurrentAs(row, bytes: bytes);
  }

  Future<String?> _saveCurrentAs(AttachmentRow row, {Uint8List? bytes}) async {
    final data = bytes ?? await _actionBytes(row);
    if (data == null) {
      return '图片下载失败';
    }
    try {
      final path = await (_saveFileAs ?? saveAttachmentAs)(data, row.name);
      if (path == null) {
        return null;
      }
      final dir = saveDirOfPath(path);
      if (dir != null) {
        await _writeMeta?.call('saveDir', dir);
      }
      return '已保存';
    } catch (err) {
      logError('fail, 附件另存为失败, name: ${row.name}, err: $err');
      return '保存失败';
    }
  }

  Future<String?> _quickSaveAll() async {
    final images = List.of(_gallery);
    final savedDir = await _readMeta?.call('saveDir');
    var ok = 0;
    final failNames = <String>[];
    for (final row in images) {
      final bytes = await _actionBytes(row);
      var saved = false;
      if (bytes != null) {
        try {
          saved = await (_quickSave ?? quickSaveImage)(bytes, row.name,
              savedDir: savedDir);
        } catch (err) {
          logError('fail, 保存全部图片单张失败, name: ${row.name}, err: $err');
        }
      }
      if (saved) {
        ok++;
      } else {
        failNames.add(row.name);
      }
    }
    if (failNames.isEmpty) {
      return '已保存 $ok 张图片';
    }
    logInfo('skip, 保存全部图片部分失败, total: ${images.length}, '
        'ok: $ok, failNameL: $failNames');
    return '已保存 $ok 张，失败 ${failNames.length} 张';
  }

  Future<String?> _deleteCurrent(AttachmentRow row) async {
    final delete = _deleteImage;
    if (delete == null) {
      logInfo('skip, 未装配删除钩子, attachment: ${row.id}');
      return null;
    }
    try {
      await delete(row);
    } catch (err) {
      logError('fail, 删除附件失败, name: ${row.name}, err: $err');
      return '删除失败';
    }
    if (!isOpen) {
      return null;
    }
    final i = _gallery.indexWhere((x) => x.id == row.id);
    if (i < 0) {
      return null;
    }
    _gallery.removeAt(i);
    if (_gallery.isEmpty) {
      close();
      return null;
    }
    if (_index > i) {
      _index--;
    } else if (_index >= _gallery.length) {
      _index = _gallery.length - 1;
    }
    final next = _gallery[_index];
    final Uint8List bytes;
    try {
      bytes = await _loadBytes!(next);
    } catch (err) {
      logError('fail, 删除后取下一张失败关窗, attachment: ${next.id}, err: $err');
      close();
      return null;
    }
    if (!isOpen) {
      return null;
    }
    final size = _memory ?? imagePreviewDefaultSize(const Size(1200, 800));
    await _transportOrNew.open(bytes, size, next.name,
        index: _index, total: _gallery.length);
    return null;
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
    _gallery = List.of(images);
    _loadBytes = loadBytes;
    _index = initialIndex.clamp(0, images.length - 1);
    final transport = _transportOrNew;
    if (transport is WebPreviewTransport) {
      transport.installNavHandler(nav);
      transport.installActionHandler(handleMenuAction);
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
    _deleteImage = null;
    _quickSave = null;
    _copyImage = null;
    _saveFileAs = null;
    if (transport != null && transport.isOpen) {
      unawaited(transport.close());
    }
  }
}

final ImagePreviewController imagePreview = ImagePreviewController();