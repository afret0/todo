import 'dart:typed_data';

import 'package:todo/sync/record.dart';
import 'package:todo/sync/store.dart';

class MemorySyncStore implements SyncStore {
  final Map<String, SyncRecord> records = {};
  final Map<String, String> metas = {};
  final Map<String, int> consumed = {};
  final Map<String, Uint8List> blobStore = {};

  @override
  Future<List<SyncRecord>> changedAfter(int afterMs, String afterId, int limit,
      {String? originDevice}) async {
    final list = records.values.where((r) {
      if (originDevice != null && r.deviceId != originDevice) {
        return false;
      }
      if (r.updatedAt != afterMs) {
        return r.updatedAt > afterMs;
      }
      return r.id.compareTo(afterId) > 0;
    }).toList()
      ..sort((a, b) {
        final byTime = a.updatedAt.compareTo(b.updatedAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
    return list.take(limit).toList();
  }

  @override
  Future<SyncRecord?> record(String table, String id) async =>
      records['$table/$id'];

  @override
  Future<void> upsert(SyncRecord record) async {
    records[record.key] = record;
  }

  @override
  Future<List<SyncRecord>> allRecords() async => records.values.toList();

  @override
  Future<void> clearRecords() async => records.clear();

  @override
  Future<int> consumedSeq(String deviceId) async => consumed[deviceId] ?? 0;

  @override
  Future<void> setConsumedSeq(String deviceId, int seq) async {
    consumed[deviceId] = seq;
  }

  @override
  Future<String?> meta(String key) async => metas[key];

  @override
  Future<void> setMeta(String key, String value) async {
    metas[key] = value;
  }

  @override
  Future<Uint8List?> blobBytes(String hash) async => blobStore[hash];

  @override
  Future<void> putBlob(String hash, Uint8List bytes) async {
    blobStore[hash] = bytes;
  }

  @override
  Future<int> pruneBlobCache() async {
    final live = records.values
        .where((r) =>
            r.table == 'attachment' &&
            !r.deleted &&
            r.payload['blobHash'] is String)
        .map((r) => r.payload['blobHash'] as String)
        .toSet();
    final stale = blobStore.keys.where((h) => !live.contains(h)).toList();
    for (final h in stale) {
      blobStore.remove(h);
    }
    return stale.length;
  }
}
