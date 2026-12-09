import 'dart:typed_data';

import 'record.dart';

abstract class SyncStore {
  Future<List<SyncRecord>> changedAfter(int afterMs, String afterId, int limit,
      {String? originDevice});

  Future<SyncRecord?> record(String table, String id);

  Future<void> upsert(SyncRecord record);

  Future<List<SyncRecord>> allRecords();

  Future<void> clearRecords();

  Future<int> consumedSeq(String deviceId);

  Future<void> setConsumedSeq(String deviceId, int seq);

  Future<String?> meta(String key);

  Future<void> setMeta(String key, String value);

  Future<Uint8List?> blobBytes(String hash);

  Future<void> putBlob(String hash, Uint8List bytes);

  Future<int> pruneBlobCache();
}
