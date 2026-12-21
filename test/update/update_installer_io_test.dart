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

  test('mac 重启脚本只等退出后 open 并清理, 替换不在脚本里', () {
    final script = macInstallScript(
        pid: 42, stagingPath: '/tmp/stage', target: '/Applications/todo.app');
    expect(script, contains('while kill -0 42'));
    expect(script, contains('open "/Applications/todo.app"'));
    expect(script, contains('rm -rf "/tmp/stage"'));
    expect(script, isNot(contains('rm -rf /Applications')));
    expect(script, isNot(contains('cp -R')));
  });

  test('macInstallSwapPaths 先拷新包到旁路再两步 mv 换包', () {
    final swap = macInstallSwapPaths(
        target: '/Applications/todo.app',
        stagingPath: '/tmp/stage',
        suffix: 't1');
    expect(swap.commands, [
      ['cp', '-R', '/tmp/stage/todo.app', '/Applications/todo.app.new'],
      ['mv', '/Applications/todo.app', '/tmp/stage/old-t1.app'],
      ['mv', '/Applications/todo.app.new', '/Applications/todo.app'],
    ]);
  });

  group('runMacInstallSwap', () {
    late MacInstallSwap swap;
    late List<List<String>> calls;

    setUp(() {
      swap = macInstallSwapPaths(
          target: '${tempDir.path}/todo.app',
          stagingPath: '${tempDir.path}/stage',
          suffix: 't1');
      calls = [];
    });

    test('成功按序执行三步返回 null', () async {
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, isNull);
      expect(calls, swap.commands);
    });

    test('拷新包被拒不动旧包', () async {
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(1, 1, '', 'Operation not permitted');
      });
      expect(fail, contains('cp'));
      expect(fail, contains('Operation not permitted'));
      expect(calls, [swap.commands.first]);
    });

    test('移走旧包被拒时旧包仍在, 只清理半成品新包', () async {
      Directory(swap.target).createSync(recursive: true);
      Directory(swap.incoming).createSync(recursive: true);
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        if (exe == 'mv' && args.first == swap.target) {
          return ProcessResult(1, 1, '', 'Operation not permitted');
        }
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, contains('mv'));
      expect(calls, [
        swap.commands[0],
        swap.commands[1],
        ['rm', '-rf', swap.incoming],
      ]);
    });

    test('新包就位被拒时回滚旧包并清理半成品', () async {
      Directory(swap.retired).createSync(recursive: true);
      Directory(swap.incoming).createSync(recursive: true);
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        if (exe == 'mv' && args.first == swap.incoming) {
          return ProcessResult(1, 1, '', 'Operation not permitted');
        }
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, contains('mv'));
      expect(calls, [
        swap.commands[0],
        swap.commands[1],
        swap.commands[2],
        ['mv', swap.retired, swap.target],
        ['rm', '-rf', swap.incoming],
      ]);
    });
  });
}
