import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'data/db_open.dart';
import 'data/drift_store.dart';
import 'state/sync_controller.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final db = await openAppDb();
    final controller = SyncController(store: DriftSyncStore(db));
    await controller.init();
    runApp(TodoApp(controller: controller));
  } catch (err) {
    logError('fail, 启动失败, err: $err');
    runApp(StartupErrorApp(message: '$err'));
  }
}

class TodoApp extends StatelessWidget {
  const TodoApp({super.key, required this.controller});

  final SyncController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Todo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.teal, brightness: Brightness.dark),
        useMaterial3: true,
        iconButtonTheme: const IconButtonThemeData(
          style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
        ),
        filledButtonTheme: const FilledButtonThemeData(
          style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
        ),
      ),
      home: HomePage(controller: controller),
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
