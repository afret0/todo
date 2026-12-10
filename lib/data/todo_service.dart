import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/app_log.dart';
import '../sync/record.dart';
import 'db.dart';
import 'drift_store.dart';

class RepeatRule {
  const RepeatRule(
      {required this.type, this.interval = 1, this.weekdays = const []});

  final String type;
  final int interval;
  final List<int> weekdays;

  Map<String, Object?> toJson() =>
      {'type': type, 'interval': interval, 'weekdays': weekdays};

  factory RepeatRule.fromJson(Map<String, Object?> json) => RepeatRule(
        type: json['type'] as String,
        interval: (json['interval'] as num?)?.toInt() ?? 1,
        weekdays: ((json['weekdays'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
      );

  String encode() => jsonEncode(toJson());

  static RepeatRule? decode(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    return RepeatRule.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>());
  }

  int? nextDue(int? dueAt) {
    if (dueAt == null) {
      return null;
    }
    final d = DateTime.fromMillisecondsSinceEpoch(dueAt);
    switch (type) {
      case 'daily':
        return DateTime(d.year, d.month, d.day + interval)
            .millisecondsSinceEpoch;
      case 'weekly':
        final days = (weekdays.isEmpty ? [d.weekday] : [...weekdays])..sort();
        for (final wd in days) {
          if (wd > d.weekday) {
            return DateTime(d.year, d.month, d.day + (wd - d.weekday))
                .millisecondsSinceEpoch;
          }
        }
        final delta = 7 * interval - d.weekday + days.first;
        return DateTime(d.year, d.month, d.day + delta).millisecondsSinceEpoch;
      case 'monthly':
        final target = DateTime(d.year, d.month + interval, 1);
        final maxDay = DateTime(target.year, target.month + 1, 0).day;
        final day = d.day > maxDay ? maxDay : d.day;
        return DateTime(target.year, target.month, day).millisecondsSinceEpoch;
      case 'yearly':
        final maxDay = DateTime(d.year + interval, d.month + 1, 0).day;
        final day = d.day > maxDay ? maxDay : d.day;
        return DateTime(d.year + interval, d.month, day).millisecondsSinceEpoch;
    }
    return null;
  }
}

class TodoService {
  TodoService({
    required this.db,
    required this.store,
    required this.deviceId,
    required this.onChanged,
  });

  final AppDb db;
  final DriftSyncStore store;
  final String deviceId;
  final void Function() onChanged;

  static const String defaultListId = 'default';
  static const int sortGap = 1024;
  static const int maxAttachmentBytes = 25 * 1024 * 1024;

  int get _now => DateTime.now().millisecondsSinceEpoch;

  int get todayMs {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
  }

  Future<void> seedDefaultList() async {
    final existing = await store.record('list', defaultListId);
    if (existing != null) {
      return;
    }
    await store.upsert(SyncRecord(
      table: 'list',
      id: defaultListId,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'title': '任务',
        'groupId': null,
        'sortKey': 0,
        'createdAt': _now,
      },
    ));
    logInfo('hit, 初始化默认清单, list: $defaultListId');
    onChanged();
  }

  Stream<List<TaskListRow>> watchLists() => (db.select(db.taskList)
        ..where((t) => t.deleted.equals(false))
        ..orderBy([
          (t) => OrderingTerm.asc(t.sortKey),
          (t) => OrderingTerm.asc(t.title),
        ]))
      .watch();

  Stream<List<ListGroupRow>> watchGroups() => (db.select(db.listGroup)
        ..where((t) => t.deleted.equals(false))
        ..orderBy([(t) => OrderingTerm.asc(t.sortKey)]))
      .watch();

  Stream<List<TaskRow>> watchTasks(String view, {String? listId}) {
    final q = db.select(db.task)..where((t) => t.deleted.equals(false));
    switch (view) {
      case 'list':
        q.where((t) => t.listId.equals(listId!));
      case 'myDay':
        q.where((t) => t.myDayOn.equals(todayMs));
      case 'important':
        q.where((t) => t.important.equals(true));
      case 'planned':
        q.where((t) => t.dueAt.isNotNull() | t.remindAt.isNotNull());
    }
    if (view == 'list' || view == 'myDay') {
      q.orderBy([
        (t) => OrderingTerm.asc(t.sortKey),
        (t) => OrderingTerm.asc(t.createdAt),
      ]);
    } else if (view == 'planned') {
      q.orderBy([(t) => OrderingTerm.asc(t.dueAt)]);
    } else {
      q.orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    }
    return q.watch();
  }

  Stream<TaskRow?> watchTask(String id) => (db.select(db.task)
        ..where((t) => t.id.equals(id))
        ..limit(1))
      .watchSingleOrNull();

  Stream<TaskListRow?> watchList(String id) => (db.select(db.taskList)
        ..where((t) => t.id.equals(id))
        ..limit(1))
      .watchSingleOrNull();

  Stream<List<StepRow>> watchSteps(String taskId) => (db.select(db.step)
        ..where((s) => s.taskId.equals(taskId) & s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.asc(s.sortKey)]))
      .watch();

  Stream<List<AttachmentRow>> watchAttachments(String taskId) =>
      (db.select(db.attachment)
            ..where((a) => a.taskId.equals(taskId) & a.deleted.equals(false))
            ..orderBy([(a) => OrderingTerm.asc(a.createdAt)]))
          .watch();

  Stream<Set<String>> watchCachedBlobHashes() => db
      .customSelect('SELECT hash FROM blob_cache',
          readsFrom: {db.blobCache})
      .watch()
      .map((rows) =>
          rows.map((r) => r.data['hash'] as String).toSet());

  Map<String, Object?> _taskPayload(TaskRow r) => {
        'listId': r.listId,
        'title': r.title,
        'notes': r.notes,
        'important': r.important,
        'myDayOn': r.myDayOn,
        'dueAt': r.dueAt,
        'remindAt': r.remindAt,
        'repeatRule': r.repeatRule,
        'completedAt': r.completedAt,
        'sortKey': r.sortKey,
        'createdAt': r.createdAt,
      };

  Future<void> _putTask(TaskRow row,
      {Map<String, Object?> changes = const {}, bool deleted = false}) async {
    final payload = _taskPayload(row)..addAll(changes);
    await store.upsert(SyncRecord(
      table: 'task',
      id: row.id,
      deleted: deleted,
      updatedAt: _now,
      deviceId: deviceId,
      payload: payload,
    ));
    onChanged();
  }

  Future<void> _putStep(StepRow row,
      {Map<String, Object?> changes = const {}, bool deleted = false}) async {
    final payload = {
      'taskId': row.taskId,
      'title': row.title,
      'completedAt': row.completedAt,
      'sortKey': row.sortKey,
      'createdAt': row.createdAt,
    }..addAll(changes);
    await store.upsert(SyncRecord(
      table: 'step',
      id: row.id,
      deleted: deleted,
      updatedAt: _now,
      deviceId: deviceId,
      payload: payload,
    ));
    onChanged();
  }

  Future<String> addTask({
    required String listId,
    required String title,
    bool important = false,
    bool myDay = false,
    int? dueAt,
  }) async {
    final id = const Uuid().v4();
    final maxRow = await (db.select(db.task)
          ..where((t) => t.listId.equals(listId) & t.deleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.sortKey)])
          ..limit(1))
        .getSingleOrNull();
    await store.upsert(SyncRecord(
      table: 'task',
      id: id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'listId': listId,
        'title': title,
        'notes': null,
        'important': important,
        'myDayOn': myDay ? todayMs : null,
        'dueAt': dueAt,
        'remindAt': null,
        'repeatRule': null,
        'completedAt': null,
        'sortKey': (maxRow?.sortKey ?? 0) + sortGap,
        'createdAt': _now,
      },
    ));
    onChanged();
    return id;
  }

  Future<void> toggleComplete(TaskRow row) async {
    if (row.completedAt != null) {
      await _putTask(row, changes: {'completedAt': null});
      return;
    }
    await _putTask(row, changes: {'completedAt': _now});
    final rule = RepeatRule.decode(row.repeatRule);
    if (rule == null || row.dueAt == null) {
      return;
    }
    final nextDue = rule.nextDue(row.dueAt);
    final nextRemind = row.remindAt != null && nextDue != null
        ? nextDue + (row.remindAt! - row.dueAt!)
        : null;
    final id = const Uuid().v4();
    await store.upsert(SyncRecord(
      table: 'task',
      id: id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: _taskPayload(row)
        ..addAll({
          'dueAt': nextDue,
          'remindAt': nextRemind,
          'completedAt': null,
          'myDayOn': null,
          'createdAt': _now,
        }),
    ));
    final steps = await (db.select(db.step)
          ..where((s) => s.taskId.equals(row.id) & s.deleted.equals(false)))
        .get();
    for (final s in steps) {
      await store.upsert(SyncRecord(
        table: 'step',
        id: const Uuid().v4(),
        deleted: false,
        updatedAt: _now,
        deviceId: deviceId,
        payload: {
          'taskId': id,
          'title': s.title,
          'completedAt': null,
          'sortKey': s.sortKey,
          'createdAt': _now,
        },
      ));
    }
    logInfo('hit, 重复任务生成下一次, task: $id, nextDue: $nextDue, steps: ${steps.length}');
    onChanged();
  }

  Future<void> toggleImportant(TaskRow row) =>
      _putTask(row, changes: {'important': !row.important});

  Future<void> setMyDay(TaskRow row, bool on) =>
      _putTask(row, changes: {'myDayOn': on ? todayMs : null});

  Future<void> setTitle(TaskRow row, String title) =>
      _putTask(row, changes: {'title': title});

  Future<void> setNotes(TaskRow row, String? notes) =>
      _putTask(row, changes: {'notes': notes});

  Future<void> setDue(TaskRow row, int? dueAt) =>
      _putTask(row, changes: {'dueAt': dueAt});

  Future<void> setRemind(TaskRow row, int? remindAt) =>
      _putTask(row, changes: {'remindAt': remindAt});

  Future<void> setRepeat(TaskRow row, RepeatRule? rule) async {
    if (rule != null && row.dueAt == null) {
      await _putTask(row,
          changes: {'repeatRule': rule.encode(), 'dueAt': todayMs});
      logInfo('hit, 重复任务补默认到期日, task: ${row.id}, dueAt: $todayMs');
      return;
    }
    await _putTask(row, changes: {'repeatRule': rule?.encode()});
  }

  Future<void> moveToList(TaskRow row, String listId) =>
      _putTask(row, changes: {'listId': listId});

  Future<void> moveTask(TaskRow row, TaskRow? prev, TaskRow? next) async {
    int key;
    if (prev == null && next == null) {
      key = sortGap;
    } else if (prev == null) {
      key = next!.sortKey ~/ 2;
    } else if (next == null) {
      key = prev.sortKey + sortGap;
    } else {
      key = (prev.sortKey + next.sortKey) ~/ 2;
      if (key <= prev.sortKey) {
        key = prev.sortKey + 1;
      }
    }
    await _putTask(row, changes: {'sortKey': key});
  }

  Future<void> moveList(
      TaskListRow row, TaskListRow? prev, TaskListRow? next) async {
    int key;
    if (prev == null && next == null) {
      key = sortGap;
    } else if (prev == null) {
      key = next!.sortKey ~/ 2;
      if (key >= next.sortKey) {
        key = next.sortKey - 1;
      }
    } else if (next == null) {
      key = prev.sortKey + sortGap;
    } else {
      key = prev.sortKey + (next.sortKey - prev.sortKey) ~/ 2;
      if (key <= prev.sortKey) {
        key = prev.sortKey + 1;
      }
    }
    await store.upsert(SyncRecord(
      table: 'list',
      id: row.id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'title': row.title,
        'groupId': row.groupId,
        'sortKey': key,
        'createdAt': row.createdAt,
      },
    ));
    onChanged();
  }

  Future<void> deleteTask(TaskRow row) async {
    await _putTask(row, deleted: true);
    final steps = await (db.select(db.step)
          ..where((s) => s.taskId.equals(row.id) & s.deleted.equals(false)))
        .get();
    for (final s in steps) {
      await _putStep(s, deleted: true);
    }
    final atts = await (db.select(db.attachment)
          ..where((a) => a.taskId.equals(row.id) & a.deleted.equals(false)))
        .get();
    for (final a in atts) {
      await _putAttachment(a, deleted: true);
    }
    await store.pruneBlobCache();
    logInfo('done, 删除任务, task: ${row.id}, steps: ${steps.length}, attachments: ${atts.length}');
    onChanged();
  }

  Future<String> addStep(String taskId, String title) async {
    final id = const Uuid().v4();
    final maxRow = await (db.select(db.step)
          ..where((s) => s.taskId.equals(taskId) & s.deleted.equals(false))
          ..orderBy([(s) => OrderingTerm.desc(s.sortKey)])
          ..limit(1))
        .getSingleOrNull();
    await store.upsert(SyncRecord(
      table: 'step',
      id: id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'taskId': taskId,
        'title': title,
        'completedAt': null,
        'sortKey': (maxRow?.sortKey ?? 0) + sortGap,
        'createdAt': _now,
      },
    ));
    onChanged();
    return id;
  }

  Future<void> toggleStep(StepRow row) => _putStep(row,
      changes: {'completedAt': row.completedAt == null ? _now : null});

  Future<void> renameStep(StepRow row, String title) =>
      _putStep(row, changes: {'title': title});

  Future<void> deleteStep(StepRow row) => _putStep(row, deleted: true);

  Map<String, Object?> _attachmentPayload(AttachmentRow r) => {
        'taskId': r.taskId,
        'name': r.name,
        'size': r.size,
        'blobHash': r.blobHash,
        'createdAt': r.createdAt,
      };

  Future<void> _putAttachment(AttachmentRow row, {bool deleted = false}) async {
    await store.upsert(SyncRecord(
      table: 'attachment',
      id: row.id,
      deleted: deleted,
      updatedAt: _now,
      deviceId: deviceId,
      payload: _attachmentPayload(row),
    ));
    onChanged();
  }

  Future<String> addAttachment({
    required String taskId,
    required String name,
    required Uint8List bytes,
  }) async {
    if (bytes.length > maxAttachmentBytes) {
      logInfo('skip, 附件超过单文件上限, name: $name, '
          'size: ${bytes.length}, max: $maxAttachmentBytes');
      throw ArgumentError('attachment too large: ${bytes.length}');
    }
    final hash = sha256.convert(bytes).toString();
    final id = const Uuid().v4();
    await db.transaction(() async {
      await store.putBlob(hash, bytes);
      await store.upsert(SyncRecord(
        table: 'attachment',
        id: id,
        deleted: false,
        updatedAt: _now,
        deviceId: deviceId,
        payload: {
          'taskId': taskId,
          'name': name,
          'size': bytes.length,
          'blobHash': hash,
          'createdAt': _now,
        },
      ));
    });
    onChanged();
    return id;
  }

  Future<void> deleteAttachment(AttachmentRow row) async {
    await _putAttachment(row, deleted: true);
    await store.pruneBlobCache();
    logInfo('done, 删除附件, attachment: ${row.id}, task: ${row.taskId}');
  }

  Future<String> addList(String title, {String? groupId}) async {
    final id = const Uuid().v4();
    final maxRow = await (db.select(db.taskList)
          ..where((t) => t.deleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.sortKey)])
          ..limit(1))
        .getSingleOrNull();
    await store.upsert(SyncRecord(
      table: 'list',
      id: id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'title': title,
        'groupId': groupId,
        'sortKey': (maxRow?.sortKey ?? 0) + sortGap,
        'createdAt': _now,
      },
    ));
    onChanged();
    return id;
  }

  Future<void> renameList(TaskListRow row, String title) async {
    await store.upsert(SyncRecord(
      table: 'list',
      id: row.id,
      deleted: false,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'title': title,
        'groupId': row.groupId,
        'sortKey': row.sortKey,
        'createdAt': row.createdAt,
      },
    ));
    onChanged();
  }

  Future<void> deleteList(TaskListRow row) async {
    await store.upsert(SyncRecord(
      table: 'list',
      id: row.id,
      deleted: true,
      updatedAt: _now,
      deviceId: deviceId,
      payload: {
        'title': row.title,
        'groupId': row.groupId,
        'sortKey': row.sortKey,
        'createdAt': row.createdAt,
      },
    ));
    final tasks = await (db.select(db.task)
          ..where((t) => t.listId.equals(row.id) & t.deleted.equals(false)))
        .get();
    for (final t in tasks) {
      await deleteTask(t);
    }
    logInfo('done, 删除清单, list: ${row.id}, tasks: ${tasks.length}');
    onChanged();
  }
}
