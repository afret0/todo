import '../core/app_log.dart';
import 'backend.dart';
import 'layout.dart';
import 'record.dart';
import 'store.dart';

class SyncReport {
  int pushed = 0;
  int pulled = 0;
  int skipped = 0;
  int newDevices = 0;
  bool rebaselined = false;
  bool compacted = false;
}

class SyncEngine {
  SyncEngine({
    required this.store,
    required this.backend,
    required this.deviceId,
    int Function()? nowMs,
    this.retentionDays = 90,
    this.lossProtect = true,
    this.pushBatchLimit = 500,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SyncStore store;
  final SyncBackend backend;
  final String deviceId;
  final int Function() _nowMs;
  int retentionDays;
  bool lossProtect;
  final int pushBatchLimit;

  static const int compactIntervalMs = 24 * 3600 * 1000;
  static const int dayMs = 86400000;

  Future<SyncReport> syncNow() async {
    final report = SyncReport();
    try {
      await _pull(report);
      report.pushed = await push();
      report.compacted = await compactIfDue();
      try {
        await store.pruneBlobCache();
      } catch (err) {
        logError('fail, 本地附件缓存清理失败, err: $err');
      }
    } catch (err) {
      logError('fail, 同步轮失败, device: $deviceId, err: $err');
      rethrow;
    }
    logInfo('done, 同步完成, pushed: ${report.pushed}, pulled: ${report.pulled}, '
        'skipped: ${report.skipped}, newDevices: ${report.newDevices}, '
        'rebaselined: ${report.rebaselined}, compacted: ${report.compacted}');
    return report;
  }

  Future<int> push() async {
    var cursorMs = int.tryParse(await store.meta('uploadCursorMs') ?? '') ?? 0;
    var cursorId = await store.meta('uploadCursorId') ?? '';
    var total = 0;
    SyncHead? head;
    while (true) {
      final batch = await store.changedAfter(cursorMs, cursorId, pushBatchLimit,
          originDevice: deviceId);
      if (batch.isEmpty) {
        break;
      }
      head ??= await _remoteHead(deviceId) ?? const SyncHead(latestSeq: 0);
      final seq = head.latestSeq + 1;
      await _uploadBlobs(batch);
      await backend.ensureDeviceDir(deviceId);
      await backend.put(
          SyncLayout.segmentKey(deviceId, seq), SyncLayout.encodeSegment(batch));
      head = SyncHead(
          latestSeq: seq,
          baselineSeq: head.baselineSeq,
          compactAt: head.compactAt);
      await backend.put(SyncLayout.headKey(deviceId), SyncLayout.encodeHead(head));
      final last = batch.last;
      cursorMs = last.updatedAt;
      cursorId = last.id;
      await store.setMeta('uploadCursorMs', '$cursorMs');
      await store.setMeta('uploadCursorId', cursorId);
      total += batch.length;
      if (batch.length < pushBatchLimit) {
        break;
      }
    }
    return total;
  }

  Future<void> _uploadBlobs(List<SyncRecord> batch) async {
    final hashes = <String>{};
    for (final r in batch) {
      if (r.table == 'attachment' && !r.deleted) {
        final hash = r.payload['blobHash'];
        if (hash is String && hash.isNotEmpty) {
          hashes.add(hash);
        }
      }
    }
    for (final hash in hashes) {
      final key = SyncLayout.blobKey(hash);
      if (await backend.exists(key)) {
        continue;
      }
      final bytes = await store.blobBytes(hash);
      if (bytes == null) {
        throw SyncBackendException('blob missing locally, hash: $hash');
      }
      await backend.putBytes(key, bytes);
      logInfo('done, 附件 blob 已上传, hash: $hash, size: ${bytes.length}');
    }
  }

  Future<void> _pull(SyncReport report) async {
    final remoteIds = await backend.listDeviceIds();
    for (final id in remoteIds) {
      if (id == deviceId) {
        continue;
      }
      final known = await store.meta('device:$id');
      if (known == null) {
        report.newDevices++;
        await store.setMeta('device:$id', '1');
        logInfo('hit, 发现新设备, device: $id');
      }
      final head = await _remoteHead(id);
      if (head == null) {
        continue;
      }
      final consumed = await store.consumedSeq(id);
      if (consumed >= head.latestSeq) {
        continue;
      }
      if (head.baselineSeq > consumed) {
        logInfo('skip, 设备离线超出保留窗口, 转重建, device: $id, '
            'consumed: $consumed, baselineSeq: ${head.baselineSeq}, retentionDays: $retentionDays');
        await bootstrap(trigger: '离线超窗');
        report.rebaselined = true;
        return;
      }
      for (var seq = consumed + 1; seq <= head.latestSeq; seq++) {
        final body = await backend.get(SyncLayout.segmentKey(id, seq));
        if (body == null) {
          logInfo('skip, 段已被压实清理, 转重建, device: $id, seq: $seq');
          await bootstrap(trigger: '段404');
          report.rebaselined = true;
          return;
        }
        final records = SyncLayout.decodeSegment(body);
        final applied = await _apply(records);
        report.pulled += applied;
        report.skipped += records.length - applied;
        await store.setConsumedSeq(id, seq);
      }
    }
  }

  Future<void> bootstrap({required String trigger}) async {
    final cursorMs = int.tryParse(await store.meta('uploadCursorMs') ?? '') ?? 0;
    final cursorId = await store.meta('uploadCursorId') ?? '';
    final pending = <SyncRecord>[];
    var pendingMs = cursorMs;
    var pendingId = cursorId;
    while (true) {
      final batch = await store.changedAfter(pendingMs, pendingId, 10000,
          originDevice: deviceId);
      pending.addAll(batch);
      if (batch.length < 10000) {
        break;
      }
      pendingMs = batch.last.updatedAt;
      pendingId = batch.last.id;
    }
    final remoteIds = await backend.listDeviceIds();
    final heads = <String, SyncHead>{};
    for (final id in remoteIds) {
      final head = await _remoteHead(id);
      if (head != null) {
        heads[id] = head;
      }
    }
    if (heads.isEmpty) {
      logInfo('skip, 远端无任何设备 head, 不重建以保护本地数据, '
          'trigger: $trigger, remoteIds: ${remoteIds.length}');
      return;
    }
    final gathered = <String, List<SyncRecord>>{};
    var remoteCount = 0;
    for (final entry in heads.entries) {
      final id = entry.key;
      final head = entry.value;
      final records = <SyncRecord>[];
      if (head.baselineSeq > 0) {
        final base =
            await backend.get(SyncLayout.baselineKey(id, head.baselineSeq));
        if (base == null) {
          throw SyncBackendException(
              'baseline missing, device: $id, seq: ${head.baselineSeq}');
        }
        records.addAll(SyncLayout.decodeBaseline(base));
      }
      for (var seq = head.baselineSeq + 1; seq <= head.latestSeq; seq++) {
        final body = await backend.get(SyncLayout.segmentKey(id, seq));
        if (body == null) {
          throw SyncBackendException(
              'bootstrap segment missing, device: $id, seq: $seq');
        }
        records.addAll(SyncLayout.decodeSegment(body));
      }
      gathered[id] = records;
      remoteCount += records.length;
    }
    if (lossProtect && remoteCount == 0) {
      logInfo('skip, 远端 head 在但记录为空, 保护开启不重建保留本地, '
          'trigger: $trigger, heads: ${heads.length}, localPending: ${pending.length}');
      return;
    }
    await store.clearRecords();
    var rebuilt = 0;
    for (final entry in heads.entries) {
      rebuilt += await _apply(gathered[entry.key]!);
      await store.setConsumedSeq(entry.key, entry.value.latestSeq);
    }
    final kept = await _apply(pending);
    logInfo('done, 基线重建完成, 触发: $trigger, rebuilt: $rebuilt, pendingKept: $kept');
  }

  Future<bool> compactIfDue() async {
    final last = int.tryParse(await store.meta('lastCompactAt') ?? '') ?? 0;
    final now = _nowMs();
    if (now - last < compactIntervalMs) {
      return false;
    }
    final head = await _remoteHead(deviceId);
    var compacted = false;
    if (head != null && head.latestSeq > head.baselineSeq) {
      final cutoff = now - retentionDays * dayMs;
      final all = await store.allRecords();
      final snapshot = all
          .where((r) =>
              r.deviceId == deviceId && (!r.deleted || r.updatedAt >= cutoff))
          .toList();
      final seq = head.latestSeq;
      await backend.put(SyncLayout.baselineKey(deviceId, seq),
          SyncLayout.encodeBaseline(snapshot, now));
      await backend.put(
          SyncLayout.headKey(deviceId),
          SyncLayout.encodeHead(
              SyncHead(latestSeq: seq, baselineSeq: seq, compactAt: now)));
      for (var s = head.baselineSeq + 1; s <= seq; s++) {
        await backend.delete(SyncLayout.segmentKey(deviceId, s));
      }
      compacted = true;
      logInfo('done, 压实完成, snapshot: ${snapshot.length}, '
          'prunedSegs: ${seq - head.baselineSeq}, retentionDays: $retentionDays, cutoff: $cutoff');
    }
    await store.setMeta('lastCompactAt', '$now');
    try {
      await _collectBlobs(now);
    } catch (err) {
      logError('fail, blob 清理失败, err: $err');
    }
    return compacted;
  }

  Future<void> _collectBlobs(int now) async {
    final blobs = await backend.listBlobs();
    if (blobs.isEmpty) {
      return;
    }
    final cutoff = now - retentionDays * dayMs;
    final live = <String>{};
    final latestRef = <String, int>{};
    for (final r in await store.allRecords()) {
      if (r.table != 'attachment') {
        continue;
      }
      final hash = r.payload['blobHash'];
      if (hash is! String || hash.isEmpty) {
        continue;
      }
      if (!r.deleted) {
        live.add(hash);
      }
      if (r.updatedAt > (latestRef[hash] ?? 0)) {
        latestRef[hash] = r.updatedAt;
      }
    }
    var deleted = 0;
    var grace = 0;
    for (final hash in blobs) {
      final metaKey = 'blobOrphan:$hash';
      if (live.contains(hash)) {
        if ((await store.meta(metaKey) ?? '').isNotEmpty) {
          await store.setMeta(metaKey, '');
        }
        continue;
      }
      final ref = latestRef[hash];
      if (ref != null) {
        if (ref >= cutoff) {
          grace++;
          continue;
        }
      } else {
        final firstSeen = int.tryParse(await store.meta(metaKey) ?? '');
        if (firstSeen == null) {
          await store.setMeta(metaKey, '$now');
          grace++;
          continue;
        }
        if (firstSeen >= cutoff) {
          grace++;
          continue;
        }
      }
      await backend.delete(SyncLayout.blobKey(hash));
      await store.setMeta(metaKey, '');
      deleted++;
    }
    if (deleted > 0 || grace > 0) {
      logInfo('done, blob 清理, deleted: $deleted, grace: $grace, '
          'retentionDays: $retentionDays');
    }
  }

  Future<int> _apply(List<SyncRecord> records) async {
    var applied = 0;
    for (final r in records) {
      final local = await store.record(r.table, r.id);
      if (local != null && !r.winsOver(local)) {
        continue;
      }
      await store.upsert(r);
      applied++;
    }
    return applied;
  }

  Future<SyncHead?> _remoteHead(String device) async {
    final body = await backend.get(SyncLayout.headKey(device));
    if (body == null) {
      return null;
    }
    return SyncLayout.decodeHead(body);
  }
}
