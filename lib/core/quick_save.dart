import 'dart:typed_data';

import 'app_log.dart';
import 'quick_save_io.dart'
    if (dart.library.js_interop) 'quick_save_web.dart' as impl;

typedef QuickImageSaveFn = Future<bool> Function(Uint8List bytes, String name,
    {String? savedDir});

const String imageAlbumName = 'todo';

Future<bool> quickSaveImage(Uint8List bytes, String name, {String? savedDir}) =>
    impl.quickSaveImage(bytes, name, savedDir: savedDir);

String safeImageFileName(String name) {
  final safe = name.replaceAll('/', '_').replaceAll('\\', '_').trim();
  return safe.isEmpty ? 'image' : safe;
}

String numberedName(String name, int n) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) {
    return '$name($n)';
  }
  return '${name.substring(0, dot)}($n)${name.substring(dot)}';
}

String? saveDirOfPath(String? path) {
  if (path == null || path.isEmpty) {
    return null;
  }
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  if (slash < 0) {
    return null;
  }
  return slash == 0 ? '/' : normalized.substring(0, slash);
}

Future<bool> quickSaveImageViaFile({
  required Uint8List bytes,
  required String name,
  required bool isMobile,
  required Future<String?> Function() downloadsDir,
  required Future<void> Function(String dir, Uint8List bytes, String name)
      writeToDir,
  required Future<void> Function(Uint8List bytes, String name) saveToAlbum,
  String? savedDir,
}) async {
  if (isMobile) {
    try {
      await saveToAlbum(bytes, name);
      return true;
    } catch (err) {
      logInfo('skip, 相册保存失败转文件保存, name: $name, err: $err');
    }
    return false;
  }
  String? downloads;
  try {
    downloads = await downloadsDir();
  } catch (err) {
    logInfo('skip, 取下载目录失败, name: $name, err: $err');
  }
  if (downloads != null && downloads.isNotEmpty) {
    try {
      await writeToDir(downloads, bytes, name);
      return true;
    } catch (err) {
      logInfo('skip, 下载夹写入失败, dir: $downloads, name: $name, err: $err');
    }
  }
  final remembered = savedDir;
  if (remembered != null &&
      remembered.isNotEmpty &&
      remembered != downloads) {
    try {
      await writeToDir(remembered, bytes, name);
      return true;
    } catch (err) {
      logInfo('skip, 记忆目录写入失败转另存为, dir: $remembered, name: $name, err: $err');
    }
  }
  return false;
}