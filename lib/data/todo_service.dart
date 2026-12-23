import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/app_log.dart';
import '../core/image_names.dart';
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

  Stream<List<TaskListRow>> watchActiveLists() => (db.select(db.taskList)
        ..where((t) => t.deleted.equals(false) & t.archivedAt.isNull())
        ..orderBy([
          (t) => OrderingTerm.asc(t.sortKey),
          (t) => OrderingTerm.asc(t.title),
        ]))
      .watch();

  Stream<List<TaskListRow>> watchArchivedLists() => (db.select(db.taskList)
        ..where((t) => t.deleted.equals(false) & t.archivedAt.isNotNull())
        ..orderBy([(t) => OrderingTerm.desc(t.archivedAt)]))
      .watch();

  Stream<List<ListGroupRow>> watchGroups() => (db.select(db.listGroup)
        ..where((t) => t.deleted.equals(false))
        ..orderBy([(t) => OrderingTerm.asc(t.sortKey)]))
      .watch();

  Stream<List<TaskRow>> watchTasks(String view,
      {String? listId, bool? createdAsc}) {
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
    if (createdAsc != null) {
      q.orderBy([
        (t) => createdAsc
            ? OrderingTerm.asc(t.createdAt)
            : OrderingTerm.desc(t.createdAt),
        (t) => createdAsc ? OrderingTerm.asc(t.id) : OrderingTerm.desc(t.id),
      ]);
    } else if (view == 'list' || view == 'myDay') {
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

  Stream<List<StepRow>> watchAllSteps() => (db.select(db.step)
        ..where((s) => s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.asc(s.sortKey)]))
      .watch();

  static List<TaskRow> searchTasks(
      List<TaskRow> tasks, List<StepRow> steps, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return tasks;
    }
    final stepTaskIds = <String>{};
    for (final s in steps) {
      if (s.title.toLowerCase().contains(q)) {
        stepTaskIds.add(s.taskId);
      }
    }
    return tasks
        .where((t) =>
            t.title.toLowerCase().contains(q) ||
            (t.notes?.toLowerCase().contains(q) ?? false) ||
            stepTaskIds.contains(t.id))
        .toList();
  }

  Stream<List<AttachmentRow>> watchAttachments(String taskId) =>
      (db.select(db.attachment)
            ..where((a) => a.taskId.equals(taskId) & a.deleted.equals(false))
            ..orderBy([
              (a) => OrderingTerm.asc(a.sortKey),
              (a) => OrderingTerm.asc(a.createdAt),
            ]))
          .watch();

  Stream<Map<String, List<AttachmentRow>>> watchTaskImages() =>
      (db.select(db.attachment)
            ..where((a) => a.deleted.equals(false))
            ..orderBy([
              (a) => OrderingTerm.asc(a.sortKey),
              (a) => OrderingTerm.asc(a.createdAt),
            ]))
          .watch()
          .map((rows) {
        final byTask = <String, List<AttachmentRow>>{};
        for (final r in rows) {
          if (isImageName(r.name)) {
            byTask.putIfAbsent(r.taskId, () => []).add(r);
          }
        }
        return byTask;
      });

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
      {Map<String, Object?> changes = const {},
      bool deleted = false,
      bool restoreArchive = true}) async {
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
    if (restoreArchive) {
      await _restoreIfRevived(row.listId);
      final movedTo = changes['listId'];
      if (movedTo is String && movedTo != row.listId) {
        await _restoreIfRevived(movedTo);
      }
    }
  }

  Map<String, Object?> _listPayload(TaskListRow r) => {
        'title': r.title,
        'groupId': r.groupId,
        'archivedAt': r.archivedAt,
        'sortKey': r.sortKey,
        'createdAt': r.createdAt,
      };

  Future<void> _putList(TaskListRow row,
      {Map<String, Object?> changes = const {}, bool deleted = false}) async {
    await store.upsert(SyncRecord(
      table: 'list',
      id: row.id,
      deleted: deleted,
      updatedAt: _now,
      deviceId: deviceId,
      payload: _listPayload(row)..addAll(changes),
    ));
    onChanged();
  }

  Future<TaskListRow?> _liveList(String id) => (db.select(db.taskList)
        ..where((t) => t.id.equals(id) & t.deleted.equals(false))
        ..limit(1))
      .getSingleOrNull();

  Future<bool> _hasLiveIncompleteTask(String listId) async {
    final row = await (db.select(db.task)
          ..where((t) =>
              t.listId.equals(listId) &
              t.deleted.equals(false) &
              t.completedAt.isNull())
          ..limit(1))
        .getSingleOrNull();
    return row != null;
  }

  Future<bool> canArchiveList(String listId) async {
    if (listId == defaultListId) {
      return false;
    }
    final list = await _liveList(listId);
    if (list == null || list.archivedAt != null) {
      return false;
    }
    final tasks = await (db.select(db.task)
          ..where((t) => t.listId.equals(listId) & t.deleted.equals(false))
          ..limit(1))
        .get();
    return tasks.isNotEmpty && !await _hasLiveIncompleteTask(listId);
  }

  Future<void> archiveList(TaskListRow row) async {
    if (!await canArchiveList(row.id)) {
      logInfo('skip, 清单不满足归档条件, 判定: 非默认清单且至少1个任务且全部完成, list: ${row.id}');
      throw ArgumentError('list is not archivable: ${row.id}');
    }
    await _putList(row, changes: {'archivedAt': _now});
    logInfo('done, 清单已归档, list: ${row.id}, title: ${row.title}');
  }

  Future<void> unarchiveList(TaskListRow row) async {
    if (row.archivedAt == null) {
      return;
    }
    await _putList(row, changes: {'archivedAt': null});
    logInfo('done, 清单已恢复, list: ${row.id}, title: ${row.title}');
  }

  Future<void> _restoreIfRevived(String listId) async {
    final list = await _liveList(listId);
    if (list == null || list.archivedAt == null) {
      return;
    }
    if (!await _hasLiveIncompleteTask(listId)) {
      return;
    }
    await _putList(list, changes: {'archivedAt': null});
    logInfo('done, 归档清单出现未完成任务自动恢复, list: $listId');
  }

  Future<int> sweepArchivedLists({required int retentionDays}) async {
    final archived = await (db.select(db.taskList)
          ..where((t) => t.deleted.equals(false) & t.archivedAt.isNotNull()))
        .get();
    var deletedCount = 0;
    for (final l in archived) {
      if (l.id == defaultListId) {
        await _putList(l, changes: {'archivedAt': null});
        logInfo('skip, 默认清单不参与归档已强制恢复, list: ${l.id}');
        continue;
      }
      if (await _hasLiveIncompleteTask(l.id)) {
        await _putList(l, changes: {'archivedAt': null});
        logInfo('done, 归档清单出现未完成任务自动恢复, list: ${l.id}');
        continue;
      }
      final deadline = l.archivedAt! + retentionDays * 86400000;
      if (_now < deadline) {
        continue;
      }
      await deleteList(l);
      deletedCount++;
      logInfo('done, 归档清单到期已清理, list: ${l.id}, title: ${l.title}, '
          'archivedAt: ${l.archivedAt}, retentionDays: $retentionDays');
    }
    return deletedCount;
  }

  Future<void> _putStep(StepRow row,
      {Map<String, Object?> changes = const {}, bool deleted = false}) async {
    final payload = {
      'taskId': row.taskId,
      'parentStepId': row.parentStepId,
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
    await _restoreIfRevived(listId);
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
    final idMap = {for (final s in steps) s.id: const Uuid().v4()};
    for (final s in steps) {
      await store.upsert(SyncRecord(
        table: 'step',
        id: idMap[s.id]!,
        deleted: false,
        updatedAt: _now,
        deviceId: deviceId,
        payload: {
          'taskId': id,
          'parentStepId':
              s.parentStepId == null ? null : idMap[s.parentStepId],
          'title': s.title,
          'completedAt': null,
          'sortKey': s.sortKey,
          'createdAt': _now,
        },
      ));
    }
    logInfo('hit, 重复任务生成下一次, task: $id, nextDue: $nextDue, steps: ${steps.length}');
    onChanged();
    await _restoreIfRevived(row.listId);
  }

  Future<void> toggleImportant(TaskRow row) =>
      _putTask(row, changes: {'important': !row.important});

  Future<void> setMyDay(TaskRow row, bool on) =>
      _putTask(row, changes: {'myDayOn': on ? todayMs : null});

  Future<bool> _taskAlive(TaskRow row) async {
    final cur = await (db.select(db.task)
          ..where((t) => t.id.equals(row.id))
          ..limit(1))
        .getSingleOrNull();
    return cur != null && !cur.deleted;
  }

  Future<void> setTitle(TaskRow row, String title) async {
    if (!await _taskAlive(row)) {
      logInfo('skip, 任务已删除拒绝标题写回, task: ${row.id}');
      return;
    }
    await _putTask(row, changes: {'title': title});
  }

  Future<void> setNotes(TaskRow row, String? notes) async {
    if (!await _taskAlive(row)) {
      logInfo('skip, 任务已删除拒绝备注写回, task: ${row.id}');
      return;
    }
    await _putTask(row, changes: {'notes': notes});
  }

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
    await _putList(row, changes: {'sortKey': key});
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

  static const int maxStepDepth = 3;

  Future<List<StepRow>> _liveSteps(String taskId) => (db.select(db.step)
        ..where((s) => s.taskId.equals(taskId) & s.deleted.equals(false)))
      .get();

  int _stepDepth(StepRow row, Map<String, StepRow> byId) {
    var depth = 1;
    var cur = row;
    while (cur.parentStepId != null && byId.containsKey(cur.parentStepId)) {
      depth++;
      cur = byId[cur.parentStepId]!;
    }
    return depth;
  }

  List<StepRow> _stepDescendants(StepRow row, List<StepRow> all) {
    final childrenOf = <String, List<StepRow>>{};
    for (final s in all) {
      if (s.parentStepId != null) {
        childrenOf.putIfAbsent(s.parentStepId!, () => []).add(s);
      }
    }
    final out = <StepRow>[];
    final queue = [...?childrenOf[row.id]];
    while (queue.isNotEmpty) {
      final s = queue.removeAt(0);
      out.add(s);
      queue.addAll(childrenOf[s.id] ?? const []);
    }
    return out;
  }

  Future<String> addStep(String taskId, String title,
      {String? parentStepId}) async {
    if (parentStepId != null) {
      final all = await _liveSteps(taskId);
      final byId = {for (final s in all) s.id: s};
      final parent = byId[parentStepId];
      if (parent == null) {
        throw ArgumentError('parent step not found: $parentStepId');
      }
      final depth = _stepDepth(parent, byId);
      if (depth >= maxStepDepth) {
        logInfo('skip, 子步骤超出最大层级, parent: $parentStepId, '
            'depth: $depth, max: $maxStepDepth');
        throw ArgumentError('step nesting exceeds $maxStepDepth levels');
      }
    }
    final id = const Uuid().v4();
    final maxRow = await (db.select(db.step)
          ..where((s) =>
              s.taskId.equals(taskId) &
              s.deleted.equals(false) &
              (parentStepId == null
                  ? s.parentStepId.isNull()
                  : s.parentStepId.equals(parentStepId)))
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
        'parentStepId': parentStepId,
        'title': title,
        'completedAt': null,
        'sortKey': (maxRow?.sortKey ?? 0) + sortGap,
        'createdAt': _now,
      },
    ));
    onChanged();
    return id;
  }

  Future<void> toggleStep(StepRow row) async {
    final completing = row.completedAt == null;
    await _putStep(row, changes: {'completedAt': completing ? _now : null});
    if (!completing) {
      return;
    }
    final pending = _stepDescendants(row, await _liveSteps(row.taskId))
        .where((s) => s.completedAt == null)
        .toList();
    for (final s in pending) {
      await _putStep(s, changes: {'completedAt': _now});
    }
  }

  Future<void> renameStep(StepRow row, String title) async {
    final cur = await (db.select(db.step)
          ..where((s) => s.id.equals(row.id))
          ..limit(1))
        .getSingleOrNull();
    if (cur == null || cur.deleted) {
      logInfo('skip, 步骤已删除拒绝改名复活, step: ${row.id}');
      return;
    }
    await _putStep(row, changes: {'title': title});
  }

  Future<void> deleteStep(StepRow row) async {
    final children = (await _liveSteps(row.taskId))
        .where((s) => s.parentStepId == row.id)
        .toList();
    for (final c in children) {
      await _putStep(c, changes: {'parentStepId': row.parentStepId});
    }
    await _putStep(row, deleted: true);
  }

  Map<String, Object?> _attachmentPayload(AttachmentRow r) => {
        'taskId': r.taskId,
        'name': r.name,
        'size': r.size,
        'blobHash': r.blobHash,
        'sortKey': r.sortKey,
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

  Future<List<AttachmentRow>> _orderedAttachments(String taskId) =>
      (db.select(db.attachment)
            ..where((a) => a.taskId.equals(taskId) & a.deleted.equals(false))
            ..orderBy([
              (a) => OrderingTerm.asc(a.sortKey),
              (a) => OrderingTerm.asc(a.createdAt),
            ]))
          .get();

  Future<List<AttachmentRow>> _renumberAttachments(
      List<AttachmentRow> atts) async {
    final result = <AttachmentRow>[];
    for (var i = 0; i < atts.length; i++) {
      final key = (i + 1) * sortGap;
      if (atts[i].sortKey == key) {
        result.add(atts[i]);
        continue;
      }
      final row = atts[i].copyWith(sortKey: key);
      await _putAttachment(row);
      result.add(row);
    }
    logInfo('done, 附件排序键间隙不足重排, task: ${atts.first.taskId}, '
        'count: ${atts.length}');
    return result;
  }

  Future<int> _attachmentSlotKey(List<AttachmentRow> atts, int index) async {
    final prev = index > 0 ? atts[index - 1] : null;
    final next = index < atts.length ? atts[index] : null;
    if (prev == null && next == null) {
      return sortGap;
    }
    if (prev == null) {
      final key = next!.sortKey ~/ 2;
      if (key < next.sortKey) {
        return key;
      }
    } else if (next == null) {
      return prev.sortKey + sortGap;
    } else {
      final key = prev.sortKey + (next.sortKey - prev.sortKey) ~/ 2;
      if (key > prev.sortKey) {
        return key;
      }
    }
    final renumbered = await _renumberAttachments(atts);
    if (index == 0) {
      return renumbered.first.sortKey ~/ 2;
    }
    final newPrev = renumbered[index - 1];
    final newNext =
        index < renumbered.length ? renumbered[index] : null;
    return newNext == null
        ? newPrev.sortKey + sortGap
        : newPrev.sortKey + (newNext.sortKey - newPrev.sortKey) ~/ 2;
  }

  Future<void> moveAttachment(
      AttachmentRow row, AttachmentRow? prev, AttachmentRow? next) async {
    final rest = (await _orderedAttachments(row.taskId))
        .where((a) => a.id != row.id)
        .toList();
    var index = rest.length;
    if (prev == null) {
      index = 0;
    } else {
      final i = rest.indexWhere((a) => a.id == prev.id);
      if (i >= 0) {
        index = i + 1;
      }
    }
    final key = await _attachmentSlotKey(rest, index);
    await _putAttachment(row.copyWith(sortKey: key));
  }

  Future<String> addAttachment({
    required String taskId,
    required String name,
    required Uint8List bytes,
    int? insertIndex,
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
      final atts = await _orderedAttachments(taskId);
      final index = insertIndex == null
          ? atts.length
          : insertIndex.clamp(0, atts.length).toInt();
      final key = await _attachmentSlotKey(atts, index);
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
          'sortKey': key,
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

  Future<void> renameList(TaskListRow row, String title) =>
      _putList(row, changes: {'title': title});

  Future<void> deleteList(TaskListRow row) async {
    await _putList(row, deleted: true);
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
