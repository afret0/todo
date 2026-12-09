import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/sync_controller.dart';
import 'settings_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.controller});

  final SyncController controller;

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SettingsPage(controller: controller)));
  }

  @override
  Widget build(BuildContext context) {
    final bindings = <ShortcutActivator, VoidCallback>{};
    if (!kIsWeb) {
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.meta
          : LogicalKeyboardKey.control;
      bindings[LogicalKeySet(modifier, LogicalKeyboardKey.comma)] =
          () => _openSettings(context);
    }
    return CallbackShortcuts(
      bindings: bindings,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final syncing = controller.syncing;
          return Scaffold(
            appBar: AppBar(
              title: const Text('Todo'),
              actions: [
                IconButton(
                  tooltip: '',
                  onPressed: syncing || !controller.configured
                      ? null
                      : () => controller.syncNow(trigger: '手动'),
                  icon: syncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync),
                ),
                IconButton(
                  tooltip: '',
                  onPressed: () => _openSettings(context),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            body: SafeArea(child: _body(context)),
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (!controller.configured) {
      return const Center(child: Text('未配置同步后端，点右上角设置开始'));
    }
    final error = controller.lastError;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('同步失败：$error', textAlign: TextAlign.center),
        ),
      );
    }
    final report = controller.lastReport;
    if (report == null) {
      return const Center(child: Text('已配置，点右上角同步按钮开始'));
    }
    return Center(
        child: Text('同步完成 ↑${report.pushed} ↓${report.pulled}'));
  }
}
