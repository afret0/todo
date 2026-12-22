import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/sync/engine.dart';
import 'package:todo/sync/record.dart';

import 'helpers/fake_backend.dart';

SyncRecord task(String id, int updatedAt, String device,
        {bool deleted = false}) =>
    SyncRecord(
      table: 'task',
      id: id,
      deleted: deleted,
      updatedAt: updatedAt,
      deviceId: device,
      payload: {
        'listId': 'l1',
        'title': '标题$id',
        'createdAt': 1,
        'important': true,
        'sortKey': 3,
      },
    );

void main() {
  late AppDb db;
  late DriftSyncStore store;

  setUp(() {
    db = AppDb(NativeDatabase.memory());
    store = DriftSyncStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('五表 upsert 往返与 tombstone', () async {
    final records = [
      const SyncRecord(
          table: 'group',
          id: 'g1',
          deleted: false,
          updatedAt: 10,
          deviceId: 'd',
          payload: {'title': '组', 'sortKey': 1, 'createdAt': 1}),
      const SyncRecord(
          table: 'list',
          id: 'l1',
          deleted: false,
          updatedAt: 10,
          deviceId: 'd',
          payload: {
            'title': '清单',
            'groupId': 'g1',
            'sortKey': 0,
            'createdAt': 1
          }),
      task('t1', 20, 'd'),
      const SyncRecord(
          table: 'step',
          id: 's1',
          deleted: false,
          updatedAt: 10,
          deviceId: 'd',
          payload: {
            'taskId': 't1',
            'parentStepId': 's0',
            'title': '步骤',
            'completedAt': null,
            'sortKey': 0,
            'createdAt': 1
          }),
      const SyncRecord(
          table: 'attachment',
          id: 'a1',
          deleted: false,
          updatedAt: 10,
          deviceId: 'd',
          payload: {
            'taskId': 't1',
            'name': 'f.png',
            'size': 123,
            'blobHash': 'abc',
            'createdAt': 1
          }),
    ];
    for (final r in records) {
      await store.upsert(r);
    }
    for (final r in records) {
      final got = await store.record(r.table, r.id);
      expect(got, isNotNull);
      expect(got!.updatedAt, r.updatedAt);
      expect(got.deviceId, r.deviceId);
    }
    expect((await store.record('task', 't1'))!.payload['title'], '标题t1');
    expect((await store.record('task', 't1'))!.payload['important'], true);
    expect(
        (await store.record('step', 's1'))!.payload['parentStepId'], 's0');

    await store.upsert(task('t1', 30, 'd', deleted: true));
    expect((await store.record('task', 't1'))!.deleted, isTrue);
    expect((await store.allRecords()).length, 5);
  });

  test('changedAfter 严格游标 + origin 过滤 + 跨表合并', () async {
    await store.upsert(task('t1', 100, 'me'));
    await store.upsert(task('t2', 100, 'other'));
    await store.upsert(task('t3', 200, 'me'));

    final all = await store.changedAfter(0, '', 10);
    expect(all.map((r) => r.id), ['t1', 't2', 't3']);
    final mine = await store.changedAfter(0, '', 10, originDevice: 'me');
    expect(mine.map((r) => r.id), ['t1', 't3']);
    final after = await store.changedAfter(100, 't1', 10);
    expect(after.map((r) => r.id), ['t2', 't3']);
  });

  test('meta/水位持久, clearRecords 不清水位', () async {
    await store.setMeta('k', 'v');
    await store.setConsumedSeq('dev-b', 7);
    await store.upsert(task('t1', 100, 'me'));

    await store.clearRecords();

    expect(await store.meta('k'), 'v');
    expect(await store.consumedSeq('dev-b'), 7);
    expect(await store.allRecords(), isEmpty);
    expect(await store.consumedSeq('unknown'), 0);
  });

  test('引擎接 drift 存储: 推送/拉取/删除全链路', () async {
    final backend = FakeBackend();
    final engineA =
        SyncEngine(store: store, backend: backend, deviceId: 'dev-a');
    await store.upsert(task('t1', 100, 'dev-a'));
    await engineA.push();

    final db2 = AppDb(NativeDatabase.memory());
    addTearDown(db2.close);
    final store2 = DriftSyncStore(db2);
    final engineB =
        SyncEngine(store: store2, backend: backend, deviceId: 'dev-b');
    await engineB.syncNow();
    expect((await store2.record('task', 't1'))!.payload['title'], '标题t1');

    await store.upsert(task('t1', 200, 'dev-a', deleted: true));
    await engineA.push();
    await engineB.syncNow();
    expect((await store2.record('task', 't1'))!.deleted, isTrue);
  });

  test('blob 缓存读写, clearRecords 不清 blob', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    await store.putBlob('h1', bytes);
    expect(await store.blobBytes('h1'), bytes);
    expect(await store.blobBytes('missing'), isNull);
    await store.clearRecords();
    expect(await store.blobBytes('h1'), bytes);
  });

  test('v1 旧库迁移出 blob_cache 与 step.parent_step_id 且数据保留', () async {
    final legacy = AppDb(NativeDatabase.memory(setup: (raw) {
      raw.execute('CREATE TABLE sync_meta ("key" TEXT NOT NULL, '
          'value TEXT NOT NULL, PRIMARY KEY ("key"))');
      raw.execute("INSERT INTO sync_meta VALUES ('k', 'v')");
      raw.execute('CREATE TABLE step (id TEXT NOT NULL PRIMARY KEY, '
          'task_id TEXT NOT NULL, title TEXT NOT NULL, '
          'completed_at INTEGER, sort_key INTEGER NOT NULL DEFAULT 0, '
          'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
          'deleted INTEGER NOT NULL DEFAULT 0, origin_device TEXT NOT NULL)');
      raw.execute("INSERT INTO step VALUES ('s1','t1','旧步骤',NULL,0,1,1,0,'d')");
      raw.execute('CREATE TABLE attachment (id TEXT NOT NULL PRIMARY KEY, '
          'task_id TEXT NOT NULL, name TEXT NOT NULL, size INTEGER NOT NULL, '
          'blob_hash TEXT NOT NULL, created_at INTEGER NOT NULL, '
          'updated_at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0, '
          'origin_device TEXT NOT NULL)');
      raw.execute('CREATE TABLE task_list (id TEXT NOT NULL PRIMARY KEY, '
          'title TEXT NOT NULL, group_id TEXT, '
          'sort_key INTEGER NOT NULL DEFAULT 0, '
          'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
          'deleted INTEGER NOT NULL DEFAULT 0, origin_device TEXT NOT NULL)');
      raw.execute('PRAGMA user_version = 1');
    }));
    final legacyStore = DriftSyncStore(legacy);
    expect(await legacyStore.meta('k'), 'v');
    await legacyStore.putBlob('h2', Uint8List.fromList([9]));
    expect(await legacyStore.blobBytes('h2'), Uint8List.fromList([9]));
    final old = await legacyStore.record('step', 's1');
    expect(old!.payload['title'], '旧步骤');
    expect(old.payload['parentStepId'], isNull);
    await legacyStore.upsert(SyncRecord(
      table: 'step',
      id: 's2',
      deleted: false,
      updatedAt: 2,
      deviceId: 'd',
      payload: {
        'taskId': 't1',
        'parentStepId': 's1',
        'title': '子步骤',
        'completedAt': null,
        'sortKey': 1024,
        'createdAt': 2,
      },
    ));
    expect(
        (await legacyStore.record('step', 's2'))!.payload['parentStepId'],
        's1');
    await legacy.close();
  });

  test('v3 旧库迁移出 attachment.sort_key 且数据保留', () async {
    final legacy = AppDb(NativeDatabase.memory(setup: (raw) {
      raw.execute('CREATE TABLE attachment (id TEXT NOT NULL PRIMARY KEY, '
          'task_id TEXT NOT NULL, name TEXT NOT NULL, size INTEGER NOT NULL, '
          'blob_hash TEXT NOT NULL, created_at INTEGER NOT NULL, '
          'updated_at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0, '
          'origin_device TEXT NOT NULL)');
      raw.execute(
          "INSERT INTO attachment VALUES ('a1','t1','旧附件',3,'h1',1,1,0,'d')");
      raw.execute('CREATE TABLE task_list (id TEXT NOT NULL PRIMARY KEY, '
          'title TEXT NOT NULL, group_id TEXT, '
          'sort_key INTEGER NOT NULL DEFAULT 0, '
          'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
          'deleted INTEGER NOT NULL DEFAULT 0, origin_device TEXT NOT NULL)');
      raw.execute('PRAGMA user_version = 3');
    }));
    final legacyStore = DriftSyncStore(legacy);
    final old = await legacyStore.record('attachment', 'a1');
    expect(old!.payload['name'], '旧附件');
    expect(old.payload['sortKey'], 0);
    await legacy.close();
  });

  test('v4 旧库迁移出 task_list.archived_at 且数据保留', () async {
    final legacy = AppDb(NativeDatabase.memory(setup: (raw) {
      raw.execute('CREATE TABLE task_list (id TEXT NOT NULL PRIMARY KEY, '
          'title TEXT NOT NULL, group_id TEXT, '
          'sort_key INTEGER NOT NULL DEFAULT 0, '
          'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, '
          'deleted INTEGER NOT NULL DEFAULT 0, origin_device TEXT NOT NULL)');
      raw.execute(
          "INSERT INTO task_list VALUES ('l1','旧清单',NULL,0,1,1,0,'d')");
      raw.execute('PRAGMA user_version = 4');
    }));
    final legacyStore = DriftSyncStore(legacy);
    final old = await legacyStore.record('list', 'l1');
    expect(old!.payload['title'], '旧清单');
    expect(old.payload['archivedAt'], isNull);
    await legacyStore.upsert(SyncRecord(
      table: 'list',
      id: 'l1',
      deleted: false,
      updatedAt: 2,
      deviceId: 'd',
      payload: {...old.payload, 'archivedAt': 123},
    ));
    expect(
        (await legacyStore.record('list', 'l1'))!.payload['archivedAt'], 123);
    await legacy.close();
  });
}
