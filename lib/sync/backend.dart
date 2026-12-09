abstract class SyncBackend {
  String get label;

  Future<String?> get(String key);

  Future<void> put(String key, String body);

  Future<void> delete(String key);

  Future<List<String>> listDeviceIds();

  Future<void> ensureDeviceDir(String deviceId);
}

class SyncBackendException implements Exception {
  SyncBackendException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'SyncBackendException($statusCode): $message';
}
