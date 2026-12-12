import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_log.dart';
import 'file_actions.dart';

typedef SharedImagesHandler = Future<void> Function(
    List<PickedAttachment> images);

class ShareImages {
  static const MethodChannel _channel = MethodChannel('todo/share');
  static SharedImagesHandler? _handler;

  static Future<void> install(SharedImagesHandler handler) async {
    _handler = handler;
    if (kIsWeb) {
      return;
    }
    _channel.setMethodCallHandler(_onNativeCall);
    await _drain();
  }

  static void uninstall() {
    _handler = null;
    if (!kIsWeb) {
      _channel.setMethodCallHandler(null);
    }
  }

  static Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == 'pending') {
      await _drain();
    }
  }

  static Future<void> _drain() async {
    final handler = _handler;
    if (handler == null) {
      return;
    }
    List<Object?>? raw;
    try {
      raw = await _channel.invokeMethod<List<Object?>>('takePending');
    } on MissingPluginException {
      return;
    } catch (err) {
      logError('fail, 取分享图片失败, err: $err');
      return;
    }
    if (raw == null || raw.isEmpty) {
      return;
    }
    final images = <PickedAttachment>[];
    for (final item in raw) {
      final map = item! as Map<Object?, Object?>;
      final name = map['name'] as String?;
      final bytes = map['bytes'] as Uint8List?;
      if (name == null || bytes == null || bytes.isEmpty) {
        logInfo('skip, 分享图片条目缺 name 或 bytes, '
            'name: $name, size: ${bytes?.length}');
        continue;
      }
      images.add(PickedAttachment(name: name, bytes: bytes));
    }
    if (images.isEmpty) {
      return;
    }
    await handler(images);
  }
}
