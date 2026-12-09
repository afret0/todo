import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'data/db_open.dart';
import 'data/drift_store.dart';
import 'data/todo_service.dart';
import 'state/sync_controller.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final db = await openAppDb();
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    await controller.init();
    final service = TodoService(
        db: db,
        store: store,
        deviceId: controller.deviceId!,
        onChanged: controller.markLocalChanged);
    await service.seedDefaultList();
    runApp(TodoApp(controller: controller, service: service));
  } catch (err) {
    logError('fail, 启动失败, err: $err');
    runApp(StartupErrorApp(message: '$err'));
  }
}

class TodoApp extends StatelessWidget {
  const TodoApp({super.key, required this.controller, required this.service});

  final SyncController controller;
  final TodoService service;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Todo',
      debugShowCheckedModeBanner: false,
      theme: buildTodoTheme(),
      home: HomePage(controller: controller, service: service),
    );
  }
}

class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('启动失败：$message', textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}
