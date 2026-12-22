import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/app_log.dart';
import '../sync/backend.dart';
import '../sync/engine.dart';
import '../sync/layout.dart';
import '../sync/s3_backend.dart';
import '../sync/store.dart';
import '../sync/webdav_backend.dart';
import 'sync_config.dart';

const Duration syncPollInterval = Duration(minutes: 5);
const Duration syncDebounce = Duration(seconds: 2);

class SyncController extends ChangeNotifier {
  SyncController(
      {required this.store,
      SyncBackend Function(SyncConfig)? backendFactory,
      this.roundStall})
      : _backendFactory = backendFactory ?? _defaultBackend;

  final SyncStore store;
  final SyncBackend Function(SyncConfig) _backendFactory;
  final Future<void> Function()? roundStall;
  Future<void> Function()? onRoundSettled;

  SyncConfig? config;
  String? deviceId;
  bool syncing = false;
  Future<void>? _round;
  bool _dirtyDuringRound = false;
  String? lastError;
  String? lastTrigger;
  SyncReport? lastReport;
  int? lastSyncAt;

  SyncEngine? _engine;
  Timer? _poll;
  Timer? _debounce;
  final Map<String, Future<Uint8List>> _blobDownloads = {};

  bool get configured => _engine != null;

  int get retentionDays => config?.retentionDays ?? 90;

  static SyncBackend _defaultBackend(SyncConfig c) {
    if (c.backend == 'webdav') {
      return WebDavBackend(
          baseUrl: c.webdavUrl, username: c.webdavUser, password: c.webdavPass);
    }
    return S3Backend(
      endpoint: Uri.parse(c.s3Endpoint),
      bucket: c.s3Bucket,
      region: c.s3Region,
      accessKey: c.s3AccessKey,
      secretKey: c.s3SecretKey,
      prefix: c.s3Prefix,
      pathStyle: c.s3PathStyle,
    );
  }

  Future<void> init() async {
    deviceId = await store.meta('deviceId');
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await store.setMeta('deviceId', deviceId!);
      logInfo('hit, 首启生成设备号, device: $deviceId');
    }
    final raw = await store.meta('syncConfig');
    if (raw != null) {
      final loaded = SyncConfig.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>());
      config = normalizeSyncConfig(loaded);
      if (config!.webdavUrl != loaded.webdavUrl ||
          config!.s3Prefix != loaded.s3Prefix) {
        logInfo(
            'hit, 存量配置使用根目录已自动补 todo 路径, webdavUrl: ${loaded.webdavUrl} -> ${config!.webdavUrl}, s3Prefix: ${loaded.s3Prefix} -> ${config!.s3Prefix}');
        await store.setMeta('syncConfig', jsonEncode(config!.toJson()));
      }
      _rebuildEngine();
    }
    _restartPoll();
    notifyListeners();
  }

  Future<void> saveConfig(SyncConfig c) async {
    final normalized = normalizeSyncConfig(c);
    if (normalized.webdavUrl != c.webdavUrl ||
        normalized.s3Prefix != c.s3Prefix) {
      logInfo(
          'hit, 配置使用根目录已自动补 todo 路径, webdavUrl: ${c.webdavUrl} -> ${normalized.webdavUrl}, s3Prefix: ${c.s3Prefix} -> ${normalized.s3Prefix}');
    }
    config = normalized;
    await store.setMeta('syncConfig', jsonEncode(normalized.toJson()));
    _rebuildEngine();
    _restartPoll();
    logInfo('done, 同步配置已保存, backend: ${c.backend}, retentionDays: ${c.retentionDays}');
    notifyListeners();
  }

  void _rebuildEngine() {
    final c = config;
    if (c == null) {
      _engine = null;
      return;
    }
    _engine = SyncEngine(
      store: store,
      backend: _backendFactory(c),
      deviceId: deviceId!,
      retentionDays: c.retentionDays,
      lossProtect: c.lossProtect,
    );
  }

  void _restartPoll() {
    _poll?.cancel();
    if (configured) {
      _poll = Timer.periodic(syncPollInterval, (_) => syncNow(trigger: '定时'));
    }
  }

  void markLocalChanged() {
    if (!configured) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(syncDebounce, () => syncNow(trigger: '变更', local: true));
  }

  Future<void> syncNow({required String trigger, bool local = false}) async {
    if (_engine == null) {
      logInfo('skip, 未配置同步后端, trigger: $trigger');
      return;
    }
    if (syncing) {
      if (local) {
        _dirtyDuringRound = true;
        logInfo('skip, 上一轮同步仍在进行, 轮后补跑本地变更, trigger: $trigger');
        return;
      }
      logInfo('skip, 已有同步轮在途, 等待其结束不另开新轮, trigger: $trigger');
      await _round;
      return;
    }
    final round = _runRound(trigger);
    _round = round;
    await round;
    if (identical(_round, round)) {
      _round = null;
    }
  }

  Future<void> _runRound(String trigger) async {
    final engine = _engine!;
    syncing = true;
    lastError = null;
    notifyListeners();
    try {
      final stall = roundStall;
      if (stall != null) {
        await stall();
      }
      lastReport = await engine.syncNow();
      lastSyncAt = DateTime.now().millisecondsSinceEpoch;
    } catch (err) {
      lastError = '$err';
      logError('fail, 同步失败, trigger: $trigger, err: $err');
    } finally {
      lastTrigger = trigger;
      syncing = false;
      notifyListeners();
    }
    if (_dirtyDuringRound) {
      _dirtyDuringRound = false;
      logInfo('hit, 轮内有本地变更被跳过, 立即补跑一轮');
      await syncNow(trigger: '补跑', local: true);
    }
    final settled = onRoundSettled;
    if (settled != null) {
      try {
        await settled();
      } catch (err) {
        logError('fail, 同步轮后置处理失败, trigger: $trigger, err: $err');
      }
    }
  }

  Future<Uint8List> ensureBlob(String hash) async {
    final cached = await store.blobBytes(hash);
    if (cached != null) {
      return cached;
    }
    final engine = _engine;
    if (engine == null) {
      logInfo('skip, 未配置同步后端无法下载附件, hash: $hash');
      throw StateError('sync not configured');
    }
    return _blobDownloads.putIfAbsent(hash, () async {
      try {
        final bytes = await engine.backend.getBytes(SyncLayout.blobKey(hash));
        if (bytes == null) {
          logInfo('skip, 远端附件 blob 不存在, hash: $hash');
          throw StateError('blob missing on remote');
        }
        if (sha256.convert(bytes).toString() != hash) {
          logError('fail, 附件内容校验不一致, hash: $hash, size: ${bytes.length}');
          throw StateError('blob hash mismatch, hash: $hash');
        }
        await store.putBlob(hash, bytes);
        logInfo('done, 附件已下载, hash: $hash, size: ${bytes.length}');
        return bytes;
      } finally {
        _blobDownloads.remove(hash);
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
