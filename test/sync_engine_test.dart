import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/sync/backend.dart';
import 'package:todo/sync/engine.dart';
import 'package:todo/sync/layout.dart';
import 'package:todo/sync/record.dart';

import 'helpers/fake_backend.dart';
import 'helpers/memory_store.dart';

SyncRecord rec(String id, int updatedAt, String device,
        {bool deleted = false}) =>
    SyncRecord(
      table: 'task',
      id: id,
      deleted: deleted,
      updatedAt: updatedAt,
      deviceId: device,
      payload: {'title': '标题$id'},
    );

SyncRecord att(String id, int updatedAt, String device, String hash,
        {bool deleted = false}) =>
    SyncRecord(
      table: 'attachment',
      id: id,
      deleted: deleted,
      updatedAt: updatedAt,
      deviceId: device,
      payload: {
        'taskId': 't1',
        'name': '$id.bin',
        'size': 3,
        'blobHash': hash,
        'createdAt': 1,
      },
    );

void seedSegment(FakeBackend backend, String device, int seq,
    List<SyncRecord> records,
    {int baselineSeq = 0}) {
  backend.objects[SyncLayout.segmentKey(device, seq)] =
      SyncLayout.encodeSegment(records);
  backend.objects[SyncLayout.headKey(device)] = SyncLayout.encodeHead(
      SyncHead(latestSeq: seq, baselineSeq: baselineSeq));
}

void main() {
  const now = 1700000000000;
  const day = SyncEngine.dayMs;

  test('下行只读 head 与缺失段, 不读基线, 二轮无段请求', () async {
    final backend = FakeBackend();
    seedSegment(backend, 'dev-b', 1, [rec('t1', 100, 'dev-b'), rec('t2', 200, 'dev-b')]);
    backend.objects[SyncLayout.segmentKey('dev-b', 2)] =
        SyncLayout.encodeSegment([rec('t3', 300, 'dev-b')]);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 2));
    final store = MemorySyncStore();
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    final report = await engine.syncNow();

    expect(report.pulled, 3);
    expect(store.records.length, 3);
    expect(backend.ops, contains('GET ${SyncLayout.segmentKey('dev-b', 1)}'));
    expect(backend.ops, contains('GET ${SyncLayout.segmentKey('dev-b', 2)}'));
    expect(backend.ops.any((o) => o.contains('baseline')), isFalse);

    backend.ops.clear();
    await engine.syncNow();
    expect(
        backend.ops.where((o) => o.startsWith('GET') && o.contains('seg-')),
        isEmpty);
    expect(backend.ops.any((o) => o.contains('baseline')), isFalse);
  });

  test('写之前必读: 先拉取合并再推送, 被远端压过的本地旧版本不上行', () async {
    final backend = FakeBackend();
    seedSegment(backend, 'dev-b', 1, [rec('t1', 500, 'dev-b')]);
    final store = MemorySyncStore();
    await store.upsert(rec('t1', 300, 'dev-a'));
    await store.upsert(rec('t2', 600, 'dev-a'));
    store.metas['lastCompactAt'] = '$now';
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    final report = await engine.syncNow();

    expect(report.pulled, 1);
    expect(report.pushed, 1);
    final seg = SyncLayout.decodeSegment(
        backend.objects[SyncLayout.segmentKey('dev-a', 1)]!);
    expect(seg.map((r) => r.id), ['t2']);
    expect(store.records['task/t1']!.deviceId, 'dev-b');
    final firstPut = backend.ops.indexWhere((o) => o.startsWith('PUT'));
    final remoteHeadGet =
        backend.ops.indexOf('GET ${SyncLayout.headKey('dev-b')}');
    expect(remoteHeadGet, lessThan(firstPut));
  });

  test('删除经 tombstone 同通道传播到另一设备', () async {
    final backend = FakeBackend();
    final storeA = MemorySyncStore();
    final engineA = SyncEngine(
        store: storeA, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    final storeB = MemorySyncStore();
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);

    await storeA.upsert(rec('t1', 100, 'dev-a'));
    await engineA.push();
    await engineB.syncNow();
    expect(storeB.records['task/t1']!.deleted, isFalse);

    await storeA.upsert(rec('t1', 200, 'dev-a', deleted: true));
    await engineA.push();
    await engineB.syncNow();
    expect(storeB.records['task/t1']!.deleted, isTrue);
  });

  test('LWW 新时间戳赢, 乱序到达不回退', () async {
    final backend = FakeBackend();
    final storeA = MemorySyncStore();
    final engineA = SyncEngine(
        store: storeA, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    await storeA.upsert(rec('t1', 500, 'dev-a'));
    await engineA.push();

    final storeB = MemorySyncStore();
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);
    await engineB.syncNow();
    expect(storeB.records['task/t1']!.updatedAt, 500);

    seedSegment(backend, 'dev-c', 1, [rec('t1', 300, 'dev-c')]);
    final report = await engineB.syncNow();
    expect(report.skipped, 1);
    expect(storeB.records['task/t1']!.updatedAt, 500);
    expect(storeB.records['task/t1']!.deviceId, 'dev-a');
  });

  test('同时间戳 deviceId 大者赢, 与到达顺序无关', () async {
    final backend = FakeBackend();
    seedSegment(backend, 'dev-b', 1, [rec('t1', 100, 'dev-b')]);
    final store = MemorySyncStore();
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-x', nowMs: () => now);
    await engine.syncNow();
    expect(store.records['task/t1']!.deviceId, 'dev-b');

    seedSegment(backend, 'dev-a', 1, [rec('t1', 100, 'dev-a')]);
    await engine.syncNow();
    expect(store.records['task/t1']!.deviceId, 'dev-b');

    final backend2 = FakeBackend();
    seedSegment(backend2, 'dev-a', 1, [rec('t1', 100, 'dev-a')]);
    seedSegment(backend2, 'dev-b', 1, [rec('t1', 100, 'dev-b')]);
    final store2 = MemorySyncStore();
    final engine2 = SyncEngine(
        store: store2, backend: backend2, deviceId: 'dev-x', nowMs: () => now);
    await engine2.syncNow();
    expect(store2.records['task/t1']!.deviceId, 'dev-b');
  });

  test('上行只推本机变更, 按批分段, 先写段后写 head', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    await store.upsert(rec('t1', 100, 'dev-a'));
    await store.upsert(rec('t2', 200, 'dev-b'));
    await store.upsert(rec('t3', 300, 'dev-a'));
    await store.upsert(rec('t4', 400, 'dev-a'));
    final engine = SyncEngine(
        store: store,
        backend: backend,
        deviceId: 'dev-a',
        nowMs: () => now,
        pushBatchLimit: 2);

    final pushed = await engine.push();

    expect(pushed, 3);
    final seg1 = SyncLayout.decodeSegment(
        backend.objects[SyncLayout.segmentKey('dev-a', 1)]!);
    final seg2 = SyncLayout.decodeSegment(
        backend.objects[SyncLayout.segmentKey('dev-a', 2)]!);
    expect(seg1.map((r) => r.id), ['t1', 't3']);
    expect(seg2.map((r) => r.id), ['t4']);
    final head =
        SyncLayout.decodeHead(backend.objects[SyncLayout.headKey('dev-a')]!);
    expect(head.latestSeq, 2);
    final putSeg =
        backend.ops.indexOf('PUT ${SyncLayout.segmentKey('dev-a', 1)}');
    final putHead = backend.ops.indexOf('PUT ${SyncLayout.headKey('dev-a')}');
    expect(putSeg, lessThan(putHead));

    expect(await engine.push(), 0);
  });

  test('压实: 快照含活记录剔老 tombstone, 旧段被清', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    await store.upsert(rec('old', now - 200 * day, 'dev-a'));
    await store.upsert(rec('gone', now - 100 * day, 'dev-a', deleted: true));
    await store.upsert(rec('new', now - day, 'dev-a'));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    await engine.push();

    final compacted = await engine.compactIfDue();

    expect(compacted, isTrue);
    final baseline = SyncLayout.decodeBaseline(
        backend.objects[SyncLayout.baselineKey('dev-a', 1)]!);
    expect(baseline.map((r) => r.id).toSet(), {'old', 'new'});
    final head =
        SyncLayout.decodeHead(backend.objects[SyncLayout.headKey('dev-a')]!);
    expect(head.baselineSeq, 1);
    expect(head.latestSeq, 1);
    expect(backend.objects.containsKey(SyncLayout.segmentKey('dev-a', 1)),
        isFalse);
    expect(await engine.compactIfDue(), isFalse);
  });

  test('离线超窗设备自动重建基线后继续增量', () async {
    final backend = FakeBackend();
    final storeA = MemorySyncStore();
    await storeA.upsert(rec('old', now - 200 * day, 'dev-a'));
    await storeA.upsert(rec('gone', now - 100 * day, 'dev-a', deleted: true));
    final engineA = SyncEngine(
        store: storeA, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    await engineA.push();
    await engineA.compactIfDue();

    final storeB = MemorySyncStore();
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);
    final report = await engineB.syncNow();
    expect(report.rebaselined, isTrue);
    expect(storeB.records.keys.toSet(), {'task/old'});
    expect(await storeB.consumedSeq('dev-a'), 1);

    backend.ops.clear();
    await storeA.upsert(rec('n2', now, 'dev-a'));
    await engineA.push();
    final report2 = await engineB.syncNow();
    expect(report2.rebaselined, isFalse);
    expect(report2.pulled, 1);
    expect(backend.ops.any((o) => o.contains('baseline')), isFalse);
    expect(backend.ops,
        isNot(contains('GET ${SyncLayout.segmentKey('dev-a', 1)}')));
    expect(backend.ops, contains('GET ${SyncLayout.segmentKey('dev-a', 2)}'));
  });

  test('重建保留未推送的本地变更', () async {
    final backend = FakeBackend();
    final storeA = MemorySyncStore();
    await storeA.upsert(rec('remote', now - 200 * day, 'dev-a'));
    final engineA = SyncEngine(
        store: storeA, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    await engineA.push();
    await engineA.compactIfDue();

    final storeB = MemorySyncStore();
    await storeB.upsert(rec('local', now, 'dev-b'));
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);
    await engineB.bootstrap(trigger: '测试重建');

    expect(storeB.records.keys.toSet(), {'task/remote', 'task/local'});
    expect(await engineB.push(), 1);
    final seg = SyncLayout.decodeSegment(
        backend.objects[SyncLayout.segmentKey('dev-b', 1)]!);
    expect(seg.single.id, 'local');
  });

  test('增量中途段 404 转重建, 重建读到新 head 的基线', () async {
    final backend = FakeBackend();
    seedSegment(backend, 'dev-a', 1, [rec('a1', 100, 'dev-a')]);
    backend.objects[SyncLayout.segmentKey('dev-a', 2)] =
        SyncLayout.encodeSegment([rec('a2', 200, 'dev-a')]);
    backend.objects[SyncLayout.segmentKey('dev-a', 3)] =
        SyncLayout.encodeSegment([rec('a3', 300, 'dev-a')]);
    backend.objects[SyncLayout.headKey('dev-a')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 3));

    final storeB = MemorySyncStore();
    await storeB.upsert(rec('a1', 100, 'dev-a'));
    await storeB.setConsumedSeq('dev-a', 1);
    var fired = false;
    backend.onGet = (key) {
      if (key == SyncLayout.segmentKey('dev-a', 2) && !fired) {
        fired = true;
        backend.objects[SyncLayout.baselineKey('dev-a', 3)] =
            SyncLayout.encodeBaseline([
          rec('a1', 100, 'dev-a'),
          rec('a2', 200, 'dev-a'),
          rec('a3', 300, 'dev-a'),
        ], now);
        backend.objects[SyncLayout.headKey('dev-a')] = SyncLayout.encodeHead(
            const SyncHead(latestSeq: 3, baselineSeq: 3, compactAt: now));
        backend.objects.remove(SyncLayout.segmentKey('dev-a', 1));
        backend.objects.remove(SyncLayout.segmentKey('dev-a', 2));
        backend.objects.remove(SyncLayout.segmentKey('dev-a', 3));
      }
    };
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);

    final report = await engineB.syncNow();

    expect(report.rebaselined, isTrue);
    expect(storeB.records.keys.toSet(), {'task/a1', 'task/a2', 'task/a3'});
    expect(await storeB.consumedSeq('dev-a'), 3);
  });

  test('段与 head 编解码往返, 中文与 tombstone 不丢', () {
    final records = [
      rec('t1', 100, 'dev-a'),
      rec('t2', 200, 'dev-a', deleted: true),
    ];
    final decoded =
        SyncLayout.decodeSegment(SyncLayout.encodeSegment(records));
    expect(decoded.length, 2);
    expect(decoded[0].payload['title'], '标题t1');
    expect(decoded[1].deleted, isTrue);

    const head = SyncHead(latestSeq: 7, baselineSeq: 3, compactAt: now);
    final head2 = SyncLayout.decodeHead(SyncLayout.encodeHead(head));
    expect(head2.latestSeq, 7);
    expect(head2.baselineSeq, 3);
    expect(head2.compactAt, now);
  });

  test('附件 push 先传缺失 blob 再写段; 已存在跳过; tombstone 不传; pull 不下载', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    final bytes = Uint8List.fromList([1, 2, 3]);
    await store.putBlob('h1', bytes);
    await store.putBlob('h2', bytes);
    backend.blobs[SyncLayout.blobKey('h2')] = bytes;
    await store.upsert(att('a1', 100, 'dev-a', 'h1'));
    await store.upsert(att('a2', 200, 'dev-a', 'h2'));
    await store.upsert(att('a3', 300, 'dev-a', 'h3', deleted: true));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await engine.push();

    expect(backend.blobs[SyncLayout.blobKey('h1')], bytes);
    expect(backend.ops, contains('EXISTS ${SyncLayout.blobKey('h2')}'));
    expect(backend.ops, isNot(contains('PUTB ${SyncLayout.blobKey('h2')}')));
    expect(backend.ops, isNot(contains('PUTB ${SyncLayout.blobKey('h3')}')));
    final putBlob =
        backend.ops.indexOf('PUTB ${SyncLayout.blobKey('h1')}');
    final putSeg =
        backend.ops.indexOf('PUT ${SyncLayout.segmentKey('dev-a', 1)}');
    final putHead =
        backend.ops.indexOf('PUT ${SyncLayout.headKey('dev-a')}');
    expect(putBlob, greaterThanOrEqualTo(0));
    expect(putBlob, lessThan(putSeg));
    expect(putSeg, lessThan(putHead));

    final storeB = MemorySyncStore();
    final engineB = SyncEngine(
        store: storeB, backend: backend, deviceId: 'dev-b', nowMs: () => now);
    backend.ops.clear();
    await engineB.syncNow();
    expect(storeB.records.keys, contains('attachment/a1'));
    expect(await storeB.blobBytes('h1'), isNull);
    expect(backend.ops.any((o) => o.startsWith('GETB')), isFalse);
  });

  test('本机 blob 缺失时 push 报错, 游标不动不写段', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    await store.upsert(att('a1', 100, 'dev-a', 'gone'));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await expectLater(engine.push(), throwsA(isA<SyncBackendException>()));
    expect(await store.meta('uploadCursorMs'), isNull);
    expect(backend.ops.any((o) => o.startsWith('PUT')), isFalse);
  });

  test('blob 清理: 活引用保留, 墓碑超窗删, 孤儿首见标记超窗删', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    final bytes = Uint8List.fromList([1]);
    for (final h in ['live', 'recent', 'old', 'orphan']) {
      backend.blobs[SyncLayout.blobKey(h)] = bytes;
    }
    await store.upsert(att('a-live', now - 200 * day, 'dev-b', 'live'));
    await store.upsert(
        att('a-recent', now - 10 * day, 'dev-a', 'recent', deleted: true));
    await store.upsert(
        att('a-old', now - 100 * day, 'dev-a', 'old', deleted: true));
    store.metas['blobOrphan:orphan'] = '${now - 100 * day}';
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await engine.compactIfDue();

    expect(backend.blobs.keys,
        containsAll([SyncLayout.blobKey('live'), SyncLayout.blobKey('recent')]));
    expect(backend.blobs.containsKey(SyncLayout.blobKey('old')), isFalse);
    expect(backend.blobs.containsKey(SyncLayout.blobKey('orphan')), isFalse);
  });

  test('同步轮后本地缓存无活引用即清, 活引用与未推送字节保留', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    final bytes = Uint8List.fromList([1, 2, 3]);
    await store.upsert(att('a1', 100, 'dev-b', 'h-del'));
    await store.upsert(att('a2', 100, 'dev-b', 'h-live'));
    await store.upsert(att('a3', 100, 'dev-a', 'h-pending'));
    for (final h in ['h-del', 'h-live', 'h-pending']) {
      await store.putBlob(h, bytes);
    }
    seedSegment(backend, 'dev-b', 1,
        [att('a1', 200, 'dev-b', 'h-del', deleted: true)]);
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await engine.syncNow();

    expect(await store.blobBytes('h-del'), isNull);
    expect(await store.blobBytes('h-live'), bytes);
    expect(await store.blobBytes('h-pending'), bytes);
    expect(backend.blobs[SyncLayout.blobKey('h-pending')], bytes);
  });

  test('无引用孤儿 blob 首见只标记, 保留窗内不删', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    backend.blobs[SyncLayout.blobKey('fresh')] = Uint8List.fromList([1]);
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await engine.compactIfDue();

    expect(backend.blobs.containsKey(SyncLayout.blobKey('fresh')), isTrue);
    expect(store.metas['blobOrphan:fresh'], '$now');
  });

  test('空远端不重建: head 全缺失时保留本地镜像与未推送变更', () async {
    final backend = FakeBackend();
    final store = MemorySyncStore();
    await store.upsert(rec('mirror', 100, 'dev-b'));
    await store.upsert(rec('pending', 200, 'dev-a'));
    await store.setConsumedSeq('dev-b', 1);
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await engine.bootstrap(trigger: '段404');

    expect(store.records.keys.toSet(), {'task/mirror', 'task/pending'});
    expect(await store.consumedSeq('dev-b'), 1);
  });

  test('重建先取齐远端再清库: baseline 缺失中断不清本地', () async {
    final backend = FakeBackend();
    backend.objects[SyncLayout.baselineKey('dev-b', 1)] =
        SyncLayout.encodeBaseline([rec('t1', 100, 'dev-b')], 100);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 1, baselineSeq: 1));
    backend.hidden.add(SyncLayout.baselineKey('dev-b', 1));
    final store = MemorySyncStore();
    await store.upsert(rec('mirror', 100, 'dev-b'));
    await store.upsert(rec('pending', 200, 'dev-a'));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await expectLater(engine.bootstrap(trigger: '离线超窗'),
        throwsA(isA<SyncBackendException>()));
    expect(store.records.keys.toSet(), {'task/mirror', 'task/pending'});
  });

  test('重建先取齐远端再清库: 段缺失中断不清本地', () async {
    final backend = FakeBackend();
    seedSegment(backend, 'dev-b', 1, [rec('t1', 100, 'dev-b')]);
    backend.objects[SyncLayout.segmentKey('dev-b', 2)] =
        SyncLayout.encodeSegment([rec('t2', 200, 'dev-b')]);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 2));
    backend.hidden.add(SyncLayout.segmentKey('dev-b', 2));
    final store = MemorySyncStore();
    await store.upsert(rec('mirror', 100, 'dev-b'));
    await store.upsert(rec('pending', 200, 'dev-a'));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);

    await expectLater(engine.bootstrap(trigger: '段404'),
        throwsA(isA<SyncBackendException>()));
    expect(store.records.keys.toSet(), {'task/mirror', 'task/pending'});
  });

  test('保护开启: head 在但远端记录为空不重建保留本地', () async {
    final backend = FakeBackend();
    backend.objects[SyncLayout.baselineKey('dev-b', 1)] =
        SyncLayout.encodeBaseline([], 100);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 1, baselineSeq: 1));
    final store = MemorySyncStore();
    await store.upsert(rec('mirror', 100, 'dev-b'));
    await store.upsert(rec('pending', 200, 'dev-a'));
    final engine = SyncEngine(
        store: store, backend: backend, deviceId: 'dev-a', nowMs: () => now);
    expect(engine.lossProtect, isTrue);

    await engine.bootstrap(trigger: '离线超窗');

    expect(store.records.keys.toSet(), {'task/mirror', 'task/pending'});
    expect(await store.consumedSeq('dev-b'), 0);
  });

  test('保护关闭: 空远端重建清空他设备镜像保留本机待推', () async {
    final backend = FakeBackend();
    backend.objects[SyncLayout.baselineKey('dev-b', 1)] =
        SyncLayout.encodeBaseline([], 100);
    backend.objects[SyncLayout.headKey('dev-b')] =
        SyncLayout.encodeHead(const SyncHead(latestSeq: 1, baselineSeq: 1));
    final store = MemorySyncStore();
    await store.upsert(rec('mirror', 100, 'dev-b'));
    await store.upsert(rec('pending', 200, 'dev-a'));
    final engine = SyncEngine(
        store: store,
        backend: backend,
        deviceId: 'dev-a',
        nowMs: () => now,
        lossProtect: false);

    await engine.bootstrap(trigger: '离线超窗');

    expect(store.records.keys.toSet(), {'task/pending'});
    expect(await store.consumedSeq('dev-b'), 1);
  });
}
