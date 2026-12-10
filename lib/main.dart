import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'core/synthetic_paste.dart';
import 'data/db_open.dart';
import 'data/drift_store.dart';
import 'data/todo_service.dart';
import 'state/app_state.dart';
import 'state/sync_controller.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SyntheticPaste.install();
  try {
    final db = await openAppDb();
    final store = DriftSyncStore(db);
    final controller = SyncController(store: store);
    await controller.init();
    final appState = AppState(store);
    await appState.init();
    final service = TodoService(
        db: db,
        store: store,
        deviceId: controller.deviceId!,
        onChanged: controller.markLocalChanged);
    await service.seedDefaultList();
    runApp(TodoApp(
        controller: controller, service: service, appState: appState));
  } catch (err) {
    logError('fail, 启动失败, err: $err');
    runApp(StartupErrorApp(message: '$err'));
  }
}

class TodoApp extends StatelessWidget {
  const TodoApp(
      {super.key,
      required this.controller,
      required this.service,
      required this.appState});

  final SyncController controller;
  final TodoService service;
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) => MaterialApp(
        title: 'Todo',
        debugShowCheckedModeBanner: false,
        theme: buildTodoTheme(dark: false),
        darkTheme: buildTodoTheme(dark: true),
        themeMode: appState.dark ? ThemeMode.dark : ThemeMode.light,
        home: HomePage(
            controller: controller, service: service, appState: appState),
      ),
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
