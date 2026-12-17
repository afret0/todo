import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/update/update_apply.dart';
import 'package:todo/update/update_installer_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HttpServer server;

  setUp(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('todo_update_dl_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('下载停滞超过 idleTimeout 报错并删除半截文件', () async {
    server.listen((req) async {
      req.response.bufferOutput = false;
      req.response.add(List.filled(90, 7));
      await req.response.flush();
    });
    var received = 0;
    await expectLater(
      downloadUpdate('http://127.0.0.1:${server.port}/stall.apk', 'stall.apk',
          onProgress: (r, t) => received = r,
          isCancelled: () => false,
          idleTimeout: const Duration(milliseconds: 200)),
      throwsA(isA<HttpException>()),
    );
    expect(received, 90);
    expect(File('${tempDir.path}/stall.apk').existsSync(), isFalse);
  });

  test('完整下载不受 idleTimeout 影响', () async {
    server.listen((req) async {
      req.response.contentLength = 100;
      req.response.add(List.filled(100, 7));
      await req.response.close();
    });
    final path = await downloadUpdate(
        'http://127.0.0.1:${server.port}/ok.apk', 'ok.apk',
        onProgress: (r, t) {},
        isCancelled: () => false,
        idleTimeout: const Duration(milliseconds: 200));
    expect(File(path).lengthSync(), 100);
  });

  test('hasQuarantineMark 裸行与路径前缀行都命中', () {
    expect(hasQuarantineMark('com.apple.quarantine'), isTrue);
    expect(hasQuarantineMark('/Applications/todo.app: com.apple.quarantine\n'),
        isTrue);
    expect(hasQuarantineMark('com.apple.provenance\n'), isFalse);
    expect(hasQuarantineMark(''), isFalse);
  });

  test('clearQuarantineAt 有标记才派 xattr -dr', () async {
    final calls = <List<String>>[];
    final ok = await clearQuarantineAt('/Applications/todo.app',
        runner: (exe, args) async {
      calls.add([exe, ...args]);
      if (args.first == '-r') {
        return ProcessResult(
            1, 0, '/Applications/todo.app: com.apple.quarantine', '');
      }
      return ProcessResult(1, 0, '', '');
    });
    expect(ok, isTrue);
    expect(calls, [
      ['xattr', '-r', '/Applications/todo.app'],
      ['xattr', '-dr', 'com.apple.quarantine', '/Applications/todo.app'],
    ]);
  });

  test('clearQuarantineAt 无标记或探测失败都不派清除', () async {
    for (final probe in [
      ProcessResult(1, 0, 'com.apple.provenance', ''),
      ProcessResult(1, 1, '', 'boom'),
    ]) {
      final calls = <List<String>>[];
      final ok = await clearQuarantineAt('/Applications/todo.app',
          runner: (exe, args) async {
        calls.add([exe, ...args]);
        return probe;
      });
      expect(ok, isFalse);
      expect(calls, [
        ['xattr', '-r', '/Applications/todo.app'],
      ]);
    }
  });

  test('clearQuarantineAt 清除命令失败返回 false', () async {
    final ok = await clearQuarantineAt('/Applications/todo.app',
        runner: (exe, args) async => args.first == '-r'
            ? ProcessResult(1, 0, 'com.apple.quarantine', '')
            : ProcessResult(1, 1, '', 'denied'));
    expect(ok, isFalse);
  });

  test('macAppBundlePath 取 .app 前缀，非 bundle 返回 null', () {
    expect(macAppBundlePath('/Applications/todo.app/Contents/MacOS/todo'),
        '/Applications/todo.app');
    expect(macAppBundlePath('/usr/bin/todo'), isNull);
  });

  test('mac 替换脚本在 cp 后 open 前清隔离', () {
    final script = macInstallScript(pid: 42, stagingPath: '/tmp/stage');
    final cp =
        script.indexOf('cp -R "/tmp/stage/todo.app" /Applications/todo.app');
    final clear = script
        .indexOf('xattr -dr com.apple.quarantine /Applications/todo.app');
    final open = script.indexOf('open /Applications/todo.app');
    expect(cp, greaterThanOrEqualTo(0));
    expect(clear, greaterThan(cp));
    expect(open, greaterThan(clear));
    expect(script, contains('while kill -0 42'));
    expect(script, contains('rm -rf "/tmp/stage"'));
  });
}
