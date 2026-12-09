import 'package:todo/sync/backend.dart';

class FakeBackend implements SyncBackend {
  final Map<String, String> objects = {};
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
}
