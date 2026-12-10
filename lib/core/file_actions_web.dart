import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'app_log.dart';
import 'file_actions.dart';

Future<List<PickedAttachment>> pickAttachments() => _pickFiles('');

Future<List<PickedAttachment>> pickImages() => _pickFiles('image/*');

Future<List<PickedAttachment>> _pickFiles(String accept) {
  final input =
      web.document.createElement('input') as web.HTMLInputElement;
  input.type = 'file';
  input.accept = accept;
  input.multiple = true;
  final completer = Completer<List<PickedAttachment>>();
  input.addEventListener(
      'change',
      (web.Event _) {
        _readPicked(input, completer);
      }.toJS);
  input.addEventListener(
      'cancel',
      (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(const []);
        }
      }.toJS);
  input.click();
  return completer.future;
}

Future<void> _readPicked(
    web.HTMLInputElement input, Completer<List<PickedAttachment>> completer) async {
  try {
    final picked = <PickedAttachment>[];
    final files = input.files;
    if (files != null) {
      for (var i = 0; i < files.length; i++) {
        final f = files.item(i)!;
        final buffer = await f.arrayBuffer().toDart;
        picked.add(PickedAttachment(
            name: f.name, bytes: buffer.toDart.asUint8List()));
      }
    }
    completer.complete(picked);
  } catch (err) {
    logError('fail, 读取所选附件失败, err: $err');
    completer.completeError(err);
  }
}

Future<String?> saveAttachmentAs(Uint8List bytes, String name) async {
  await _download(bytes, name);
  return null;
}

Future<void> openAttachment(Uint8List bytes, String name, String hash) =>
    _download(bytes, name);

Future<void> _download(Uint8List bytes, String name) async {
  final blob = web.Blob(
      [bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream'));
  final url = web.URL.createObjectURL(blob);
  final anchor =
      web.document.createElement('a') as web.HTMLAnchorElement;
  anchor.href = url;
  anchor.download = name;
  anchor.click();
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}