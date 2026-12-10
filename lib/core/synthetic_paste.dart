import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_log.dart';

class SyntheticPaste {
  static const MethodChannel _channel = MethodChannel('todo/synthetic_paste');

  static void install() {
    _channel.setMethodCallHandler((call) async {
      final intent = switch (call.method) {
        'paste' => const PasteTextIntent(SelectionChangedCause.keyboard),
        'selectAll' =>
          const SelectAllTextIntent(SelectionChangedCause.keyboard),
        'copy' => CopySelectionTextIntent.copy,
        'cut' =>
          const CopySelectionTextIntent.cut(SelectionChangedCause.keyboard),
        'undo' => const UndoTextIntent(SelectionChangedCause.keyboard),
        'redo' => const RedoTextIntent(SelectionChangedCause.keyboard),
        _ => null,
      };
      if (intent == null) {
        logInfo('skip, 合成按键方法未知, method: ${call.method}');
        return;
      }
      final context =
          WidgetsBinding.instance.focusManager.primaryFocus?.context;
      if (context == null) {
        logInfo('skip, 合成按键无焦点节点, method: ${call.method}');
        return;
      }
      Actions.maybeInvoke(context, intent);
    });
  }
}
