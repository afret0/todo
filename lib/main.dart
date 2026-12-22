import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'core/dialog_dir_memory.dart';
import 'core/synthetic_paste.dart';
import 'data/db_open.dart';
import 'data/drift_store.dart';
import 'data/todo_service.dart';
import 'image_preview_app.dart';
import 'state/app_state.dart';
import 'state/sync_controller.dart';
import 'state/window_prefs.dart';
import 'ui/home_page.dart';
import 'ui/image_preview_controller.dart';
import 'ui/theme.dart';
import 'update/update_installer.dart';

Future<String> _subWindowArguments() async {
  try {
    final controller = await WindowController.fromCurrentEngine();
    return controller.arguments;
  } catch (_) {
    return '';
  }
}

bool get _isDesktopNative =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_isDesktopNative) {
    final windowArgs = await _subWindowArguments();
    if (windowArgs.isNotEmpty) {
      runApp(ImagePreviewApp(arguments: windowArgs));
      return;
    }
    imagePreview.installControlChannel();
  }
  SyntheticPaste.install();
  try {
    final db = await openAppDb();
    final store = DriftSyncStore(db);
    DialogDirMemory.install(read: store.meta, write: store.setMeta);
    if (_isDesktopNative) {
      imagePreview.installBoundsMemory(read: store.meta, write: store.setMeta);
      activeWindowSession =
          await WindowSession.init(read: store.meta, write: store.setMeta);
    }
    final controller = SyncController(store: store);
    await controller.init();
    final appState = AppState(store);
    await appState.init();
    final service = TodoService(
        db: db,
        store: store,
        deviceId: controller.deviceId!,
        onChanged: controller.markLocalChanged);
    controller.onRoundSettled = () =>
        service.sweepArchivedLists(retentionDays: controller.retentionDays);
    await service.seedDefaultList();
    await service.sweepArchivedLists(retentionDays: controller.retentionDays);
    if (_isDesktopNative || kIsWeb) {
      imagePreview.installMenuActions(
        deleteImage: service.deleteAttachment,
        read: store.meta,
        write: store.setMeta,
      );
    }
    runApp(TodoApp(
        controller: controller, service: service, appState: appState));
    unawaited(clearSelfQuarantine());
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
        theme: buildTodoTheme(
            dark: false,
            fontFamily: appState.fontFamily,
            fontScale: appState.fontScale / 100),
        darkTheme: buildTodoTheme(
            dark: true,
            fontFamily: appState.fontFamily,
            fontScale: appState.fontScale / 100),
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
