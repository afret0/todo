import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/ui/theme.dart';
import 'package:todo/ui/update_dialog.dart';
import 'package:todo/update/update_apply.dart';
import 'package:todo/update/update_checker.dart';
import 'package:todo/update/update_download.dart';

import '../helpers/memory_store.dart';

void main() {
  late MemorySyncStore store;

  setUp(() => store = MemorySyncStore());

  const release = UpdateRelease(
    version: '9.9.9',
    pageUrl: 'https://example.com/release',
    assets: [
      UpdateAsset(name: 'todo_9.9.9.dmg', url: 'https://x/dmg', size: 1048576),
    ],
  );

  Widget wrap(Widget child) => MaterialApp(
        theme: buildTodoTheme(dark: true),
        home: Scaffold(body: child),
      );

  testWidgets('跳过此版本落库并关闭', (tester) async {
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    expect(find.text('发现新版本 v9.9.9'), findsOneWidget);
    await tester.tap(find.text('跳过此版本'));
    await tester.pumpAndSettle();
    expect(store.metas[updateSkippedVersionKey], '9.9.9');
    expect(find.text('发现新版本 v9.9.9'), findsNothing);
  });

  testWidgets('静默下载已就绪时立即更新直接安装', (tester) async {
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name,
              {required onProgress, required isCancelled}) async =>
          '/tmp/fake.dmg',
    );
    SilentUpdateDownload.instance = manager;
    String? installedPath;
    UpdateDialog.installOverride = (path) async {
      installedPath = path;
      return 'ok';
    };
    addTearDown(() {
      SilentUpdateDownload.instance = SilentUpdateDownload();
      UpdateDialog.installOverride = null;
    });
    manager.ensureStarted(release);
    await manager.waitReady();
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    expect(find.text('更新包已下载完成，点击立即更新直接安装'), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(installedPath, '/tmp/fake.dmg');
    expect(find.text('发现新版本 v9.9.9'), findsNothing);
  });

  testWidgets('跳过此版本同时取消静默下载任务', (tester) async {
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name,
              {required onProgress, required isCancelled}) =>
          Completer<String>().future,
    );
    SilentUpdateDownload.instance = manager;
    addTearDown(() {
      manager.cancel();
      SilentUpdateDownload.instance = SilentUpdateDownload();
    });
    manager.ensureStarted(release);
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    expect(manager.downloading, isTrue);
    await tester.tap(find.text('跳过此版本'));
    await tester.pumpAndSettle();
    expect(store.metas[updateSkippedVersionKey], '9.9.9');
    expect(manager.version, isNull);
  });

  testWidgets('无当前平台资产时回退打开下载页', (tester) async {
    const noAsset = UpdateRelease(
        version: '9.9.9', pageUrl: 'https://example.com/release', assets: []);
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: noAsset)));
    await tester.pump();
    expect(find.text('立即更新'), findsNothing);
    expect(find.text('打开下载页'), findsOneWidget);
  });

  testWidgets('下载中点立即更新: 按钮变下载中并提示自动安装, 完成后自动安装', (tester) async {
    final gate = Completer<String>();
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name, {required onProgress, required isCancelled}) =>
          gate.future,
    );
    SilentUpdateDownload.instance = manager;
    String? installedPath;
    UpdateDialog.installOverride = (path) async {
      installedPath = path;
      return 'ok';
    };
    addTearDown(() {
      manager.cancel();
      SilentUpdateDownload.instance = SilentUpdateDownload();
      UpdateDialog.installOverride = null;
    });
    manager.ensureStarted(release);
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    expect(find.text('更新包大小 1.0 MB'), findsOneWidget);
    expect(find.text('0 B / 1.0 MB'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator));
    expect(bar.value, 0.0);
    await tester.tap(find.text('立即更新'));
    await tester.pump();
    expect(find.text('下载中…'), findsOneWidget);
    expect(find.text('下载完成后自动继续安装，可关闭窗口，下载会在后台继续'), findsOneWidget);
    final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '下载中…'));
    expect(button.onPressed, isNull);
    gate.complete('/tmp/fake.dmg');
    await tester.pumpAndSettle();
    expect(installedPath, '/tmp/fake.dmg');
    expect(find.text('发现新版本 v9.9.9'), findsNothing);
  });

  testWidgets('安装等待期按钮显示正在安装且不可再点', (tester) async {
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name,
              {required onProgress, required isCancelled}) async =>
          '/tmp/fake.dmg',
    );
    SilentUpdateDownload.instance = manager;
    final gate = Completer<String>();
    var calls = 0;
    UpdateDialog.installOverride = (path) {
      calls++;
      return gate.future;
    };
    addTearDown(() {
      SilentUpdateDownload.instance = SilentUpdateDownload();
      UpdateDialog.installOverride = null;
    });
    manager.ensureStarted(release);
    await manager.waitReady();
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    await tester.tap(find.text('立即更新'));
    await tester.pump();
    expect(find.text('正在安装…'), findsOneWidget);
    final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '正在安装…'));
    expect(button.onPressed, isNull);
    expect(calls, 1);
    gate.complete('ok');
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v9.9.9'), findsNothing);
  });

  testWidgets('静默下载失败后点立即更新自动重试, 仍失败提示可重试或打开下载页', (tester) async {
    var attempts = 0;
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) async {
        attempts++;
        throw Exception('boom');
      },
    );
    SilentUpdateDownload.instance = manager;
    addTearDown(() {
      SilentUpdateDownload.instance = SilentUpdateDownload();
    });
    manager.ensureStarted(release);
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    expect(find.text('立即更新'), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('更新失败，点立即更新重试，或打开下载页'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(attempts, 3);
    expect(find.text('更新失败，点立即更新重试，或打开下载页'), findsOneWidget);
  });

  testWidgets('替换被系统拒绝时提示 App 管理授权并可重试', (tester) async {
    final manager = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (n, s) async => null,
      mirrorResolve: (version, a) async => null,
      downloader: (url, name,
              {required onProgress, required isCancelled}) async =>
          '/tmp/fake.dmg',
    );
    SilentUpdateDownload.instance = manager;
    UpdateDialog.installOverride = (path) async =>
        throw const UpdateReplaceException('「mv」exit 1: Operation not permitted');
    addTearDown(() {
      SilentUpdateDownload.instance = SilentUpdateDownload();
      UpdateDialog.installOverride = null;
    });
    manager.ensureStarted(release);
    await manager.waitReady();
    await tester.pumpWidget(wrap(UpdateDialog(store: store, release: release)));
    await tester.pump();
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('替换应用被系统拒绝'), findsOneWidget);
    expect(find.textContaining('App 管理'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
  });
}
