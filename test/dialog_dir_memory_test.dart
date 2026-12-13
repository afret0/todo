import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/dialog_dir_memory.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DialogDirMemory', () {
    late Map<String, String> meta;
    late List<String> writes;

    setUp(() {
      meta = {};
      writes = [];
      DialogDirMemory.install(
        read: (key) async => meta[key],
        write: (key, value) async {
          writes.add('$key=$value');
          meta[key] = value;
        },
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    });

    tearDown(() {
      DialogDirMemory.uninstall();
      debugDefaultTargetPlatformOverride = null;
    });

    test('记成功后下次读到父目录', () async {
      expect(await DialogDirMemory.initialDir('pickDir'), isNull);
      await DialogDirMemory.rememberPath('pickDir', '/Users/a/Pics/图.png');
      expect(await DialogDirMemory.initialDir('pickDir'), '/Users/a/Pics');
      expect(writes, ['pickDir=/Users/a/Pics']);
    });

    test('windows 反斜杠路径归一化取父目录', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await DialogDirMemory.rememberPath('pickDir', r'C:\Users\a\b.png');
      expect(await DialogDirMemory.initialDir('pickDir'), 'C:/Users/a');
    });

    test('取消/空路径/纯文件名不写记忆', () async {
      await DialogDirMemory.rememberPath('pickDir', null);
      await DialogDirMemory.rememberPath('pickDir', '');
      await DialogDirMemory.rememberPath('pickDir', '裸文件名.png');
      expect(writes, isEmpty);
      expect(await DialogDirMemory.initialDir('pickDir'), isNull);
    });

    test('移动端不读不写（相册无目录概念）', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      meta['pickDir'] = '/Users/a/Pics';
      expect(await DialogDirMemory.initialDir('pickDir'), isNull);
      await DialogDirMemory.rememberPath('pickDir', '/cache/pick/图.png');
      expect(writes, isEmpty);
      expect(meta['pickDir'], '/Users/a/Pics');
    });

    test('未安装读写钩子静默降级', () async {
      DialogDirMemory.uninstall();
      expect(await DialogDirMemory.initialDir('pickDir'), isNull);
      await DialogDirMemory.rememberPath('pickDir', '/Users/a/Pics/图.png');
      expect(writes, isEmpty);
    });

    test('读失败降级 null, 写失败不外抛', () async {
      DialogDirMemory.install(
        read: (_) async => throw StateError('读坏了'),
        write: (_, _) async => throw StateError('写坏了'),
      );
      expect(await DialogDirMemory.initialDir('pickDir'), isNull);
      await DialogDirMemory.rememberPath('pickDir', '/Users/a/Pics/图.png');
    });

    test('pick 与 save 两类目录互不串', () async {
      await DialogDirMemory.rememberPath('pickDir', '/Users/a/Pics/x.png');
      await DialogDirMemory.rememberPath('saveDir', '/Users/a/Out/y.png');
      expect(await DialogDirMemory.initialDir('pickDir'), '/Users/a/Pics');
      expect(await DialogDirMemory.initialDir('saveDir'), '/Users/a/Out');
    });
  });
}