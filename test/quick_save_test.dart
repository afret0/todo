import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:todo/core/quick_save.dart';
import 'package:todo/core/quick_save_io.dart' as io;

void main() {
  final bytes = Uint8List.fromList([1, 2, 3]);

  group('命名与目录', () {
    test('同名加序号', () {
      expect(numberedName('a.png', 1), 'a(1).png');
      expect(numberedName('a.tar.gz', 2), 'a.tar(2).gz');
      expect(numberedName('无扩展名', 3), '无扩展名(3)');
      expect(numberedName('.png', 1), '.png(1)');
    });

    test('另存为路径提取目录', () {
      expect(saveDirOfPath('/a/b/c.png'), '/a/b');
      expect(saveDirOfPath(r'C:\Users\x\d.png'), 'C:/Users/x');
      expect(saveDirOfPath('/c.png'), '/');
      expect(saveDirOfPath('c.png'), isNull);
      expect(saveDirOfPath(null), isNull);
      expect(saveDirOfPath(''), isNull);
    });

    test('文件名清洗', () {
      expect(safeImageFileName('a/b\\c.png'), 'a_b_c.png');
      expect(safeImageFileName('  '), 'image');
    });
  });

  group('快速保存回落链', () {
    final writes = <String>[];
    final albums = <String>[];
    String? downloads = '/downloads';
    final failDirs = <String>{};
    var albumFails = false;

    setUp(() {
      writes.clear();
      albums.clear();
      downloads = '/downloads';
      failDirs.clear();
      albumFails = false;
    });

    Future<bool> run({bool isMobile = false, String? savedDir}) =>
        quickSaveImageViaFile(
          bytes: bytes,
          name: 'x.png',
          isMobile: isMobile,
          downloadsDir: () async => downloads,
          writeToDir: (dir, b, name) async {
            if (failDirs.contains(dir)) {
              throw const FileSystemException('denied');
            }
            writes.add(dir);
          },
          saveToAlbum: (b, name) async {
            if (albumFails) {
              throw StateError('denied');
            }
            albums.add(name);
          },
          savedDir: savedDir,
        );

    test('桌面下载夹优先, 不碰相册与记忆目录', () async {
      expect(await run(savedDir: '/remembered'), isTrue);
      expect(writes, ['/downloads']);
      expect(albums, isEmpty);
    });

    test('下载夹失败回落记忆目录', () async {
      failDirs.add('/downloads');
      expect(await run(savedDir: '/remembered'), isTrue);
      expect(writes, ['/remembered']);
    });

    test('下载夹与记忆目录都失败返回 false 交另存为', () async {
      failDirs.addAll(['/downloads', '/remembered']);
      expect(await run(savedDir: '/remembered'), isFalse);
      expect(await run(), isFalse);
    });

    test('记忆目录与下载夹相同不重试', () async {
      failDirs.add('/downloads');
      expect(await run(savedDir: '/downloads'), isFalse);
    });

    test('无下载目录时用记忆目录', () async {
      downloads = null;
      expect(await run(savedDir: '/remembered'), isTrue);
      expect(writes, ['/remembered']);
    });

    test('手机走相册不碰下载夹', () async {
      expect(await run(isMobile: true), isTrue);
      expect(albums, ['x.png']);
      expect(writes, isEmpty);
    });

    test('手机相册失败返回 false 交另存为', () async {
      albumFails = true;
      expect(await run(isMobile: true), isFalse);
      expect(writes, isEmpty);
    });
  });

  group('io 写盘', () {
    test('下载目录不可得回落记忆目录, 同名自动加序号', () async {
      final dir = await Directory.systemTemp.createTemp('todo-quick-save');
      try {
        expect(
            await io.quickSaveImage(bytes, 'x.png', savedDir: dir.path), isTrue);
        expect(
            await io.quickSaveImage(bytes, 'x.png', savedDir: dir.path), isTrue);
        expect(File(p.join(dir.path, 'x.png')).readAsBytesSync(), bytes);
        expect(File(p.join(dir.path, 'x(1).png')).readAsBytesSync(), bytes);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}