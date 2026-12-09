import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/main.dart';
import 'package:todo/state/sync_config.dart';
import 'package:todo/state/sync_controller.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';

import 'helpers/fake_backend.dart';
import 'helpers/memory_store.dart';

void main() {
  testWidgets('未配置时同步按钮禁用', (tester) async {
    final controller = SyncController(store: MemorySyncStore());
    await controller.init();
    await tester.pumpWidget(TodoApp(controller: controller));
    await tester.pump();

    final button = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.sync));
    expect(button.onPressed, isNull);
    expect(find.textContaining('未配置'), findsOneWidget);

    controller.dispose();
    await tester.pump(const Duration(milliseconds: 20));
  });

  testWidgets('手动同步按钮触发同步并显示结果', (tester) async {
    final backend = FakeBackend();
    backend.objects[SyncLayout.segmentKey('dev-b', 1)] =
        SyncLayout.encodeSegment([
      const SyncRecord(
          table: 'task',
          id: 't1',
          deleted: false,
          updatedAt: 100,
          deviceId: 'dev-b',
          payload: {'listId': 'l1', 'title': 'x', 'createdAt': 1}),
    ]);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 1));
    final controller = SyncController(
        store: MemorySyncStore(), backendFactory: (_) => backend);
    await controller.init();
    await controller.saveConfig(const SyncConfig(
        backend: 'webdav', webdavUrl: 'https://dav.example.com/todo/'));
    await tester.pumpWidget(TodoApp(controller: controller));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.sync));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.lastReport, isNotNull);
    expect(controller.lastReport!.pulled, 1);
    expect(find.textContaining('↓1'), findsOneWidget);

    controller.dispose();
    await tester.pump(const Duration(milliseconds: 20));
  });
}
