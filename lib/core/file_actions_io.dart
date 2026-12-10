import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_log.dart';
import 'file_actions.dart';

const MethodChannel _macFileChannel = MethodChannel('todo/file');

Future<List<PickedAttachment>> pickAttachments() async {
  try {
    final files = await FilePicker.pickFiles();
    final picked = <PickedAttachment>[];
    for (final f in files) {
      picked.add(PickedAttachment(name: f.name, bytes: await f.readAsBytes()));
    }
    return picked;
  } catch (err) {
    logError('fail, 选择附件失败, err: $err');
    rethrow;
  }
}

Future<List<PickedAttachment>> pickImages() async {
  try {
    final android = Platform.isAndroid;
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      compressionQuality: android ? 90 : 0,
      darwinOptions: DarwinOptions(
          assetRepresentationMode: android
              ? DarwinAssetRepresentationMode.automatic
              : DarwinAssetRepresentationMode.compatible),
    );
    final picked = <PickedAttachment>[];
    for (final f in files) {
      picked.add(PickedAttachment(name: f.name, bytes: await f.readAsBytes()));
    }
    return picked;
  } catch (err) {
    logError('fail, 选择图片失败, err: $err');
    rethrow;
  }
}

Future<String?> saveAttachmentAs(Uint8List bytes, String name) async {
  final uri = await FilePicker.saveFile(
      dialogTitle: '另存为', fileName: name, bytes: bytes);
  return uri?.toFilePath();
}

Future<void> openAttachment(Uint8List bytes, String name, String hash) async {
  final safeName = name.replaceAll('/', '_').replaceAll('\\', '_');
  final dir = Directory(p.join(
      (await getTemporaryDirectory()).path, 'attachments', hash));
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, safeName.isEmpty ? 'file' : safeName));
  if (!await file.exists() || await file.length() != bytes.length) {
    await file.writeAsBytes(bytes, flush: true);
  }
  if (Platform.isMacOS) {
    await _macFileChannel.invokeMethod('open', {'path': file.path});
    return;
  }
  final result = await OpenFilex.open(file.path);
  if (result.type != ResultType.done) {
    logInfo('skip, 系统打开附件未成功, name: $name, message: ${result.message}');
    throw StateError(result.message);
  }
}