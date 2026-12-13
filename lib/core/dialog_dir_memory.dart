import 'package:flutter/foundation.dart';

import 'app_log.dart';
import 'quick_save.dart';

typedef ReadMetaFn = Future<String?> Function(String key);
typedef WriteMetaFn = Future<void> Function(String key, String value);

class DialogDirMemory {
  static ReadMetaFn? _read;
  static WriteMetaFn? _write;

  static void install({required ReadMetaFn read, required WriteMetaFn write}) {
    _read = read;
    _write = write;
  }

  static void uninstall() {
    _read = null;
    _write = null;
  }

  static bool get _desktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static Future<String?> initialDir(String key) async {
    final read = _read;
    if (read == null || !_desktop) {
      return null;
    }
    try {
      return await read(key);
    } catch (err) {
      logInfo('skip, 读记忆目录失败用默认, key: $key, err: $err');
      return null;
    }
  }

  static Future<void> rememberPath(String key, String? path) async {
    final write = _write;
    if (write == null || !_desktop) {
      return;
    }
    final dir = saveDirOfPath(path);
    if (dir == null) {
      return;
    }
    try {
      await write(key, dir);
    } catch (err) {
      logError('fail, 写记忆目录失败, key: $key, dir: $dir, err: $err');
    }
  }
}