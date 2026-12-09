import 'dart:typed_data';

abstract class SyncBackend {
  String get label;

  Future<String?> get(String key);

  Future<void> put(String key, String body);

  Future<void> delete(String key);

  Future<List<String>> listDeviceIds();

  Future<void> ensureDeviceDir(String deviceId);

  Future<bool> exists(String key);

  Future<Uint8List?> getBytes(String key);

  Future<void> putBytes(String key, Uint8List bytes);

  Future<List<String>> listBlobs();
}

class SyncBackendException implements Exception {
  SyncBackendException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'SyncBackendException($statusCode): $message';
}
