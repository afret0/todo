import 'dart:io';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'quick_save.dart';

Future<bool> quickSaveImage(Uint8List bytes, String name,
        {String? savedDir}) =>
    quickSaveImageViaFile(
      bytes: bytes,
      name: name,
      isMobile: Platform.isAndroid || Platform.isIOS,
      downloadsDir: () async => (await getDownloadsDirectory())?.path,
      writeToDir: _writeToDir,
      saveToAlbum: _saveToAlbum,
      savedDir: savedDir,
    );

Future<void> _writeToDir(String dirPath, Uint8List bytes, String name) async {
  final dir = Directory(dirPath);
  await dir.create(recursive: true);
  final safe = safeImageFileName(name);
  var candidate = safe;
  var n = 0;
  while (await File(p.join(dir.path, candidate)).exists()) {
    n++;
    if (n > 999) {
      throw StateError('too many name collisions: $safe');
    }
    candidate = numberedName(safe, n);
  }
  await File(p.join(dir.path, candidate)).writeAsBytes(bytes, flush: true);
}

Future<void> _saveToAlbum(Uint8List bytes, String name) => Gal.putImageBytes(
      bytes,
      album: imageAlbumName,
      name: p.basenameWithoutExtension(safeImageFileName(name)),
    );