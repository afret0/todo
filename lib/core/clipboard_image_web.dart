import 'dart:js_interop';
import 'dart:typed_data';

import 'app_log.dart';

extension type _Clipboard._(JSObject _) implements JSObject {
  external JSPromise<JSArray<_ClipboardItem>> read();
}

extension type _ClipboardItem._(JSObject _) implements JSObject {
  external JSArray<JSString> get types;
  external JSPromise<_Blob> getType(JSString type);
}

extension type _Blob._(JSObject _) implements JSObject {
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _Navigator._(JSObject _) implements JSObject {
  external _Clipboard get clipboard;
}

extension type _Global._(JSObject _) implements JSObject {
  external _Navigator get navigator;
}

Future<Uint8List?> readClipboardImagePlatform() async {
  try {
    final items =
        await _Global._(globalContext).navigator.clipboard.read().toDart;
    for (final item in items.toDart) {
      final types = item.types.toDart.map((t) => t.toDart).toList();
      if (!types.contains('image/png')) {
        continue;
      }
      final blob = await item.getType('image/png'.toJS).toDart;
      final buf = await blob.arrayBuffer().toDart;
      return buf.toDart.asUint8List();
    }
    return null;
  } catch (err) {
    logError('fail, web 剪贴板读取失败按无图处理, err: $err');
    return null;
  }
}
