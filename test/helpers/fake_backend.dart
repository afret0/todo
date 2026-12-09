import 'dart:typed_data';

import 'package:todo/sync/backend.dart';

class FakeBackend implements SyncBackend {
  final Map<String, String> objects = {};
  final Map<String, Uint8List> blobs = {};
  final List<String> ops = [];
  final Set<String> hidden = {};
  void Function(String key)? onGet;

  @override
  String get label => 'fake';

  @override
  Future<String?> get(String key) async {
    ops.add('GET $key');
    onGet?.call(key);
    if (hidden.contains(key)) {
      return null;
    }
    return objects[key];
  }

  @override
  Future<void> put(String key, String body) async {
    ops.add('PUT $key');
    objects[key] = body;
  }

  @override
  Future<void> delete(String key) async {
    ops.add('DELETE $key');
    objects.remove(key);
    blobs.remove(key);
  }

  @override
  Future<List<String>> listDeviceIds() async {
    ops.add('LIST devices');
    final ids = <String>{};
    for (final key in objects.keys) {
      final parts = key.split('/');
      if (parts.length >= 3 && parts[0] == 'devices') {
        ids.add(parts[1]);
      }
    }
    return ids.toList()..sort();
  }

  @override
  Future<void> ensureDeviceDir(String deviceId) async {
    ops.add('MKDIR $deviceId');
  }

  @override
  Future<bool> exists(String key) async {
    ops.add('EXISTS $key');
    return blobs.containsKey(key) || objects.containsKey(key);
  }

  @override
  Future<Uint8List?> getBytes(String key) async {
    ops.add('GETB $key');
    return blobs[key];
  }

  @override
  Future<void> putBytes(String key, Uint8List bytes) async {
    ops.add('PUTB $key');
    blobs[key] = bytes;
  }

  @override
  Future<List<String>> listBlobs() async {
    ops.add('LIST blobs');
    return blobs.keys
        .where((k) => k.startsWith('blobs/'))
        .map((k) => k.substring('blobs/'.length))
        .toList()
      ..sort();
  }
}
