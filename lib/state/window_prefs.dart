import 'dart:async';
import 'dart:convert';

import 'package:nativeapi/nativeapi.dart' show DisplayManager, Rectangle;
import 'package:window_manager/window_manager.dart';

import '../core/app_log.dart';

const String windowBoundsKey = 'uiWindowBounds';
const String windowMaximizedKey = 'uiWindowMaximized';
const Duration windowSaveDelay = Duration(milliseconds: 500);

typedef ReadMetaFn = Future<String?> Function(String key);
typedef WriteMetaFn = Future<void> Function(String key, String value);

WindowSession? activeWindowSession;

class WindowPrefs {
  static const double defaultWidth = 1300;
  static const double defaultHeight = 900;

  static Rectangle defaultBounds(Rectangle workArea) {
    final width =
        workArea.width < defaultWidth ? workArea.width * 0.9 : defaultWidth;
    final height =
        workArea.height < defaultHeight ? workArea.height * 0.9 : defaultHeight;
    return Rectangle(
      x: workArea.x + (workArea.width - width) / 2,
      y: workArea.y + (workArea.height - height) / 2,
      width: width,
      height: height,
    );
  }

  static double? _finiteNum(Object? value) =>
      value is num ? value.toDouble() : null;

  static Rectangle? decodeBounds(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    Object? parsed;
    try {
      parsed = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (parsed is! Map<String, dynamic>) return null;
    final x = _finiteNum(parsed['x']);
    final y = _finiteNum(parsed['y']);
    final width = _finiteNum(parsed['width']);
    final height = _finiteNum(parsed['height']);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        !x.isFinite ||
        !y.isFinite ||
        !width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0) {
      return null;
    }
    return Rectangle(x: x, y: y, width: width, height: height);
  }

  static String encodeBounds(Rectangle bounds) => jsonEncode({
        'x': bounds.x,
        'y': bounds.y,
        'width': bounds.width,
        'height': bounds.height,
      });

  static bool overlapsWorkArea(Rectangle bounds, List<Rectangle> workAreas) {
    for (final area in workAreas) {
      if (bounds.x < area.x + area.width &&
          bounds.x + bounds.width > area.x &&
          bounds.y < area.y + area.height &&
          bounds.y + bounds.height > area.y) {
        return true;
      }
    }
    return false;
  }

  static Rectangle restoreBounds(
    Rectangle? saved,
    List<Rectangle> workAreas,
    Rectangle primaryWorkArea,
  ) {
    if (saved == null || !overlapsWorkArea(saved, workAreas)) {
      return defaultBounds(primaryWorkArea);
    }
    return saved;
  }
}

class WindowSession {
  WindowSession._(this._write, this._window)
      : _windowId = _window.id,
        _maximized = _window.isMaximized,
        _fullScreen = _window.isFullScreen,
        _minimized = _window.isMinimized;

  final WriteMetaFn _write;
  final Window _window;
  final int _windowId;
  bool _maximized;
  bool _fullScreen;
  bool _minimized;
  Timer? _saveTimer;
  ListenerId? _listenerId;
  String? _lastSavedBounds;
  bool? _lastSavedMaximized;

  static Future<WindowSession?> init({
    required ReadMetaFn read,
    required WriteMetaFn write,
  }) async {
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      logInfo('skip, 取不到当前窗口不做窗口记忆');
      return null;
    }
    final displays = DisplayManager.instance.getAll();
    final workAreas = [for (final display in displays) display.workArea];
    for (final display in displays) {
      display.dispose();
    }
    final primary = DisplayManager.instance.getPrimary();
    if (primary == null) {
      logInfo('skip, 取不到主屏工作区沿用系统默认窗口位置, displayCount: ${displays.length}');
    } else {
      final primaryWorkArea = primary.workArea;
      primary.dispose();
      final savedRaw = await _readMeta(read, windowBoundsKey);
      final saved = WindowPrefs.decodeBounds(savedRaw);
      final restored =
          WindowPrefs.restoreBounds(saved, workAreas, primaryWorkArea);
      window.bounds = restored;
      logInfo(saved != null && restored == saved
          ? 'done, 窗口恢复已存尺寸位置, bounds: $restored'
          : 'skip, 无有效已存窗口或完全离屏回默认居中, 已存: $savedRaw, bounds: $restored');
      if (await _readMeta(read, windowMaximizedKey) == 'true') {
        window.maximize();
        logInfo('done, 窗口按已存状态最大化');
      }
    }
    window.show();
    window.focus();
    final session = WindowSession._(write, window);
    session._listenerId = WindowManager.instance.addListener(session._onEvent);
    return session;
  }

  static Future<String?> _readMeta(ReadMetaFn read, String key) async {
    try {
      return await read(key);
    } catch (err) {
      logInfo('skip, 读窗口记忆失败用默认, key: $key, err: $err');
      return null;
    }
  }

  void _onEvent(WindowEvent event) {
    if (event.windowId != _windowId) return;
    switch (event) {
      case WindowMaximizedEvent():
        _maximized = true;
      case WindowRestoredEvent():
        _maximized = false;
        _minimized = false;
      case WindowMinimizedEvent():
        _minimized = true;
      case WindowEnteredFullScreenEvent():
        _fullScreen = true;
      case WindowExitedFullScreenEvent():
        _fullScreen = false;
      default:
        break;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(windowSaveDelay, _save);
  }

  Future<void> _save() async {
    if (_lastSavedMaximized != _maximized) {
      final value = _maximized ? 'true' : 'false';
      try {
        await _write(windowMaximizedKey, value);
        _lastSavedMaximized = _maximized;
        logInfo('done, 窗口最大化状态已落库, maximized: $_maximized');
      } catch (err) {
        logError('fail, 写窗口最大化状态失败, maximized: $_maximized, err: $err');
      }
    }
    if (_maximized || _fullScreen || _minimized) {
      logInfo(
          'skip, 特殊窗口状态不记尺寸位置, maximized: $_maximized, minimized: $_minimized, fullScreen: $_fullScreen');
      return;
    }
    final bounds = _window.bounds;
    if (bounds.width <= 0 || bounds.height <= 0) {
      logInfo('skip, 窗口尺寸非法不落库, bounds: $bounds');
      return;
    }
    final encoded = WindowPrefs.encodeBounds(bounds);
    if (encoded == _lastSavedBounds) return;
    try {
      await _write(windowBoundsKey, encoded);
      _lastSavedBounds = encoded;
      logInfo('done, 窗口尺寸位置已落库, bounds: $bounds');
    } catch (err) {
      logError('fail, 写窗口尺寸位置失败, bounds: $bounds, err: $err');
    }
  }

  void dispose() {
    _saveTimer?.cancel();
    final listenerId = _listenerId;
    if (listenerId != null) {
      WindowManager.instance.removeListener(listenerId);
    }
    _window.dispose();
  }
}