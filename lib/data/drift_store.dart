import 'package:drift/drift.dart';

import '../core/app_log.dart';
import '../sync/record.dart';
import '../sync/store.dart';
import 'db.dart';

class DriftSyncStore implements SyncStore {
  DriftSyncStore(this.db);

  final AppDb db;

  static const Map<String, String> _sqlTables = {
    'group': 'list_group',
    'list': 'task_list',
    'task': 'task',
    'step': 'step',
    'attachment': 'attachment',
  };

  static int? _int(Object? v) => (v as num?)?.toInt();

  @override
  Future<List<SyncRecord>> changedAfter(int afterMs, String afterId, int limit,
      {String? originDevice}) async {
    final merged = <SyncRecord>[];
    for (final sqlTable in _sqlTables.values) {
      merged.addAll(
          await _changedTable(sqlTable, afterMs, afterId, limit, originDevice));
    }
    merged.sort((a, b) {
      final byTime = a.updatedAt.compareTo(b.updatedAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return merged.take(limit).toList();
  }

  Future<List<SyncRecord>> _changedTable(String sqlTable, int afterMs,
      String afterId, int limit, String? originDevice) async {
    final where =
        StringBuffer('(updated_at > ? OR (updated_at = ? AND id > ?))');
    final vars = [
      Variable.withInt(afterMs),
      Variable.withInt(afterMs),
      Variable.withString(afterId),
    ];
    if (originDevice != null) {
      where.write(' AND origin_device = ?');
      vars.add(Variable.withString(originDevice));
    }
    final rows = await db.customSelect(
      'SELECT * FROM $sqlTable WHERE $where '
      'ORDER BY updated_at ASC, id ASC LIMIT $limit',
      variables: vars,
    ).get();
    return rows.map((r) => _fromRow(sqlTable, r.data)).toList();
  }

  @override
  Future<SyncRecord?> record(String table, String id) async {
    final sqlTable = _sqlTables[table]!;
    final rows = await db.customSelect(
      'SELECT * FROM $sqlTable WHERE id = ?',
      variables: [Variable.withString(id)],
    ).get();
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(sqlTable, rows.first.data);
  }

  @override
  Future<void> upsert(SyncRecord record) {
    final p = record.payload;
    switch (record.table) {
      case 'group':
        return db.into(db.listGroup).insertOnConflictUpdate(
              ListGroupCompanion.insert(
                id: record.id,
                title: p['title'] as String,
                sortKey: Value(_int(p['sortKey']) ?? 0),
                createdAt: _int(p['createdAt'])!,
                updatedAt: record.updatedAt,
                deleted: Value(record.deleted),
                originDevice: record.deviceId,
              ),
            );
      case 'list':
        return db.into(db.taskList).insertOnConflictUpdate(
              TaskListCompanion.insert(
                id: record.id,
                title: p['title'] as String,
                groupId: Value(p['groupId'] as String?),
                archivedAt: Value(_int(p['archivedAt'])),
                sortKey: Value(_int(p['sortKey']) ?? 0),
                createdAt: _int(p['createdAt'])!,
                updatedAt: record.updatedAt,
                deleted: Value(record.deleted),
                originDevice: record.deviceId,
              ),
            );
      case 'task':
        return db.into(db.task).insertOnConflictUpdate(
              TaskCompanion.insert(
                id: record.id,
                listId: p['listId'] as String,
                title: p['title'] as String,
                notes: Value(p['notes'] as String?),
                important: Value(p['important'] as bool? ?? false),
                myDayOn: Value(_int(p['myDayOn'])),
                dueAt: Value(_int(p['dueAt'])),
                remindAt: Value(_int(p['remindAt'])),
                repeatRule: Value(p['repeatRule'] as String?),
                completedAt: Value(_int(p['completedAt'])),
                sortKey: Value(_int(p['sortKey']) ?? 0),
                createdAt: _int(p['createdAt'])!,
                updatedAt: record.updatedAt,
                deleted: Value(record.deleted),
                originDevice: record.deviceId,
              ),
            );
      case 'step':
        return db.into(db.step).insertOnConflictUpdate(
              StepCompanion.insert(
                id: record.id,
                taskId: p['taskId'] as String,
                parentStepId: Value(p['parentStepId'] as String?),
                title: p['title'] as String,
                completedAt: Value(_int(p['completedAt'])),
                sortKey: Value(_int(p['sortKey']) ?? 0),
                createdAt: _int(p['createdAt'])!,
                updatedAt: record.updatedAt,
                deleted: Value(record.deleted),
                originDevice: record.deviceId,
              ),
            );
      case 'attachment':
        return db.into(db.attachment).insertOnConflictUpdate(
              AttachmentCompanion.insert(
                id: record.id,
                taskId: p['taskId'] as String,
                name: p['name'] as String,
                size: _int(p['size'])!,
                blobHash: p['blobHash'] as String,
                sortKey: Value(_int(p['sortKey']) ?? 0),
                createdAt: _int(p['createdAt'])!,
                updatedAt: record.updatedAt,
                deleted: Value(record.deleted),
                originDevice: record.deviceId,
              ),
            );
    }
    throw ArgumentError('unknown sync table: ${record.table}');
  }

  @override
  Future<List<SyncRecord>> allRecords() async {
    final all = <SyncRecord>[];
    for (final sqlTable in _sqlTables.values) {
      final rows = await db.customSelect('SELECT * FROM $sqlTable').get();
      all.addAll(rows.map((r) => _fromRow(sqlTable, r.data)));
    }
    return all;
  }

  @override
  Future<void> clearRecords() async {
    await db.transaction(() async {
      for (final sqlTable in _sqlTables.values) {
        await db.customStatement('DELETE FROM $sqlTable');
      }
    });
  }

  @override
  Future<int> consumedSeq(String deviceId) async {
    final rows = await (db.select(db.deviceWatermark)
          ..where((t) => t.device.equals(deviceId)))
        .get();
    if (rows.isEmpty) {
      return 0;
    }
    return rows.first.seq;
  }

  @override
  Future<void> setConsumedSeq(String deviceId, int seq) {
    return db.into(db.deviceWatermark).insertOnConflictUpdate(
        DeviceWatermarkCompanion.insert(device: deviceId, seq: seq));
  }

  @override
  Future<String?> meta(String key) async {
    final rows = await (db.select(db.syncMeta)
          ..where((t) => t.key.equals(key)))
        .get();
    if (rows.isEmpty) {
      return null;
    }
    return rows.first.value;
  }

  @override
  Future<void> setMeta(String key, String value) {
    return db
        .into(db.syncMeta)
        .insertOnConflictUpdate(SyncMetaCompanion.insert(key: key, value: value));
  }

  @override
  Future<Uint8List?> blobBytes(String hash) async {
    final rows = await (db.select(db.blobCache)
          ..where((t) => t.hash.equals(hash)))
        .get();
    return rows.firstOrNull?.bytes;
  }

  @override
  Future<void> putBlob(String hash, Uint8List bytes) {
    return db
        .into(db.blobCache)
        .insertOnConflictUpdate(BlobCacheCompanion.insert(hash: hash, bytes: bytes));
  }

  @override
  Future<int> pruneBlobCache() async {
    final deleted = await db.customUpdate(
      'DELETE FROM blob_cache WHERE hash NOT IN '
      '(SELECT blob_hash FROM attachment WHERE deleted = 0)',
      updates: {db.blobCache},
      updateKind: UpdateKind.delete,
    );
    if (deleted > 0) {
      logInfo('done, 本地附件缓存已清理, deleted: $deleted');
    }
    return deleted;
  }

  SyncRecord _fromRow(String sqlTable, Map<String, Object?> d) {
    final payload = switch (sqlTable) {
      'list_group' => {
          'title': d['title'],
          'sortKey': d['sort_key'],
          'createdAt': d['created_at'],
        },
      'task_list' => {
          'title': d['title'],
          'groupId': d['group_id'],
          'archivedAt': d['archived_at'],
          'sortKey': d['sort_key'],
          'createdAt': d['created_at'],
        },
      'task' => {
          'listId': d['list_id'],
          'title': d['title'],
          'notes': d['notes'],
          'important': (d['important'] as int) != 0,
          'myDayOn': d['my_day_on'],
          'dueAt': d['due_at'],
          'remindAt': d['remind_at'],
          'repeatRule': d['repeat_rule'],
          'completedAt': d['completed_at'],
          'sortKey': d['sort_key'],
          'createdAt': d['created_at'],
        },
      'step' => {
          'taskId': d['task_id'],
          'parentStepId': d['parent_step_id'],
          'title': d['title'],
          'completedAt': d['completed_at'],
          'sortKey': d['sort_key'],
          'createdAt': d['created_at'],
        },
      'attachment' => {
          'taskId': d['task_id'],
          'name': d['name'],
          'size': d['size'],
          'blobHash': d['blob_hash'],
          'sortKey': d['sort_key'],
          'createdAt': d['created_at'],
        },
      _ => throw ArgumentError('unknown sql table: $sqlTable'),
    };
    final contract =
        _sqlTables.entries.firstWhere((e) => e.value == sqlTable).key;
    return SyncRecord(
      table: contract,
      id: d['id'] as String,
      deleted: (d['deleted'] as int) != 0,
      updatedAt: d['updated_at'] as int,
      deviceId: d['origin_device'] as String,
      payload: payload,
    );
  }
}
