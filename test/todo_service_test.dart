import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/db.dart';
import 'package:todo/data/drift_store.dart';
import 'package:todo/data/todo_service.dart';
import 'package:todo/sync/record.dart';

int ms(int y, int m, int d) => DateTime(y, m, d).millisecondsSinceEpoch;

void main() {
  late AppDb db;
  late DriftSyncStore store;
  late TodoService service;
  var changes = 0;

  setUp(() {
    db = AppDb(NativeDatabase.memory());
    store = DriftSyncStore(db);
    changes = 0;
    service = TodoService(
        db: db, store: store, deviceId: 'dev-a', onChanged: () => changes++);
  });

  tearDown(() async {
    await db.close();
  });

  Future<TaskRow> taskRow(String id) =>
      (db.select(db.task)..where((t) => t.id.equals(id))).getSingle();

  Future<StepRow> stepRow(String id) =>
      (db.select(db.step)..where((s) => s.id.equals(id))).getSingle();

  Future<TaskListRow> listRow(String id) =>
      (db.select(db.taskList)..where((t) => t.id.equals(id))).getSingle();

  group('RepeatRule.nextDue', () {
    test('各周期推进与月末钳制', () {
      final cases = [
        (const RepeatRule(type: 'daily'), ms(2026, 1, 1), ms(2026, 1, 2)),
        (const RepeatRule(type: 'daily', interval: 3), ms(2026, 1, 1),
            ms(2026, 1, 4)),
        (const RepeatRule(type: 'weekly', weekdays: [1, 3, 5]),
            ms(2026, 1, 7), ms(2026, 1, 9)),
        (const RepeatRule(type: 'weekly', weekdays: [1, 3, 5]),
            ms(2026, 1, 9), ms(2026, 1, 12)),
        (const RepeatRule(type: 'monthly'), ms(2026, 1, 31), ms(2026, 2, 28)),
        (const RepeatRule(type: 'yearly'), ms(2024, 2, 29), ms(2025, 2, 28)),
      ];
      for (final (rule, due, expected) in cases) {
        expect(rule.nextDue(due), expected,
            reason: '${rule.encode()} from $due');
      }
      expect(const RepeatRule(type: 'daily').nextDue(null), isNull);
    });

    test('编解码往返一致', () {
      const rule =
          RepeatRule(type: 'weekly', interval: 2, weekdays: [1, 3, 5]);
      final decoded = RepeatRule.decode(rule.encode())!;
      expect(decoded.type, 'weekly');
      expect(decoded.interval, 2);
      expect(decoded.weekdays, [1, 3, 5]);
      expect(RepeatRule.decode(null), isNull);
      expect(RepeatRule.decode(''), isNull);
    });
  });

  test('默认清单固定 id 且幂等', () async {
    await service.seedDefaultList();
    await service.seedDefaultList();
    final lists = await service.watchLists().first;
    expect(lists.length, 1);
    expect(lists.single.id, TodoService.defaultListId);
    expect(lists.single.title, '任务');
  });

  test('新任务 sortKey 递增且列表按 sortKey 排序', () async {
    await service.seedDefaultList();
    final a = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final b = await service.addTask(
        listId: TodoService.defaultListId, title: 'b');
    expect((await taskRow(a)).sortKey, TodoService.sortGap);
    expect((await taskRow(b)).sortKey, TodoService.sortGap * 2);
    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    expect(rows.map((r) => r.title).toList(), ['a', 'b']);
    expect(changes, greaterThan(0));
  });

  test('勾选完成再取消', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    await service.toggleComplete(await taskRow(id));
    expect((await taskRow(id)).completedAt, isNotNull);
    await service.toggleComplete(await taskRow(id));
    expect((await taskRow(id)).completedAt, isNull);
  });

  test('完成重复任务生成下一次并克隆未完成步骤', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: '晨跑', myDay: true);
    final due = ms(2026, 1, 1);
    await service.setDue(await taskRow(id), due);
    await service.setRemind(await taskRow(id), due + 9 * 3600 * 1000);
    await service.setRepeat(await taskRow(id), const RepeatRule(type: 'daily'));
    final s1 = await service.addStep(id, '热身');
    await service.addStep(id, '拉伸');
    await service.toggleStep(
        await (db.select(db.step)..where((s) => s.id.equals(s1)))
            .getSingle());

    await service.toggleComplete(await taskRow(id));

    expect((await taskRow(id)).completedAt, isNotNull);
    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    expect(rows.length, 2);
    final next = rows.firstWhere((r) => r.id != id);
    expect(next.dueAt, ms(2026, 1, 2));
    expect(next.remindAt, ms(2026, 1, 2) + 9 * 3600 * 1000);
    expect(next.myDayOn, isNull);
    expect(next.completedAt, isNull);
    final steps = await service.watchSteps(next.id).first;
    expect(steps.map((s) => s.title).toSet(), {'热身', '拉伸'});
    expect(steps.every((s) => s.completedAt == null), isTrue);
    expect(steps.every((s) => s.id != s1), isTrue);
  });

  test('子步骤三级封顶, 第四级与不存在父级拒绝', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final s1 = await service.addStep(t, '一');
    final s2 = await service.addStep(t, '二', parentStepId: s1);
    final s3 = await service.addStep(t, '三', parentStepId: s2);
    expect((await stepRow(s2)).parentStepId, s1);
    expect((await stepRow(s3)).parentStepId, s2);
    await expectLater(
        service.addStep(t, '四', parentStepId: s3), throwsArgumentError);
    await expectLater(
        service.addStep(t, '孤', parentStepId: 'nope'), throwsArgumentError);
  });

  test('子步骤 sortKey 在同父兄弟间递增', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final r1 = await service.addStep(t, '根一');
    final c1 = await service.addStep(t, '子一', parentStepId: r1);
    final c2 = await service.addStep(t, '子二', parentStepId: r1);
    final r2 = await service.addStep(t, '根二');
    expect((await stepRow(c1)).sortKey, TodoService.sortGap);
    expect((await stepRow(c2)).sortKey, 2 * TodoService.sortGap);
    expect((await stepRow(r2)).sortKey, 2 * TodoService.sortGap);
  });

  test('完成父步骤带完全部子孙, 取消父不联动子', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final s1 = await service.addStep(t, '一');
    final s2 = await service.addStep(t, '二', parentStepId: s1);
    final s3 = await service.addStep(t, '三', parentStepId: s2);
    final other = await service.addStep(t, '另');

    await service.toggleStep(await stepRow(s1));
    expect((await stepRow(s1)).completedAt, isNotNull);
    expect((await stepRow(s2)).completedAt, isNotNull);
    expect((await stepRow(s3)).completedAt, isNotNull);
    expect((await stepRow(other)).completedAt, isNull);

    await service.toggleStep(await stepRow(s1));
    expect((await stepRow(s1)).completedAt, isNull);
    expect((await stepRow(s2)).completedAt, isNotNull);
    expect((await stepRow(s3)).completedAt, isNotNull);

    await service.toggleStep(await stepRow(s3));
    expect((await stepRow(s3)).completedAt, isNull);
    expect((await stepRow(s2)).completedAt, isNotNull);
  });

  test('删除父步骤子升一层, 删顶层子变根', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final s1 = await service.addStep(t, '一');
    final s2 = await service.addStep(t, '二', parentStepId: s1);
    final s3 = await service.addStep(t, '三', parentStepId: s2);

    await service.deleteStep(await stepRow(s2));
    expect((await store.record('step', s2))!.deleted, isTrue);
    expect((await stepRow(s3)).parentStepId, s1);

    await service.deleteStep(await stepRow(s1));
    expect((await stepRow(s3)).parentStepId, isNull);
    expect((await service.watchSteps(t).first).map((s) => s.id), [s3]);
  });

  test('已删步骤改名不复活', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final s = await service.addStep(t, '旧名');
    final stale = await stepRow(s);
    await service.deleteStep(stale);

    await service.renameStep(stale, '防抖窗内写回');
    expect((await stepRow(s)).deleted, isTrue);
    expect(await service.watchSteps(t).first, isEmpty);
  });

  test('已删任务标题备注写回不复活', () async {
    await service.seedDefaultList();
    final t = await service.addTask(
        listId: TodoService.defaultListId, title: 't');
    final stale = await taskRow(t);
    await service.deleteTask(stale);

    await service.setTitle(stale, '防抖窗内标题');
    await service.setNotes(stale, '防抖窗内备注');
    final row = await taskRow(t);
    expect(row.deleted, isTrue);
    expect(row.title, 't');
    expect(row.notes, isNull);
  });

  test('完成重复任务克隆保留子步骤层级且映射新 id', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: '晨跑');
    await service.setDue(await taskRow(id), ms(2026, 1, 1));
    await service.setRepeat(await taskRow(id), const RepeatRule(type: 'daily'));
    final s1 = await service.addStep(id, '热身');
    final s2 = await service.addStep(id, '压腿', parentStepId: s1);

    await service.toggleComplete(await taskRow(id));

    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    final next = rows.firstWhere((r) => r.id != id);
    final steps = await service.watchSteps(next.id).first;
    expect(steps.length, 2);
    final parent = steps.firstWhere((s) => s.title == '热身');
    final child = steps.firstWhere((s) => s.title == '压腿');
    expect(parent.parentStepId, isNull);
    expect(child.parentStepId, parent.id);
    expect(parent.id, isNot(s1));
    expect(child.id, isNot(s2));
    expect(steps.every((s) => s.completedAt == null), isTrue);
  });

  test('删除任务级联步骤墓碑', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final stepId = await service.addStep(id, 's');
    await service.deleteTask(await taskRow(id));
    expect((await store.record('task', id))!.deleted, isTrue);
    expect((await store.record('step', stepId))!.deleted, isTrue);
    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    expect(rows, isEmpty);
  });

  test('删除清单级联任务', () async {
    await service.seedDefaultList();
    final listId = await service.addList('工作');
    final taskId = await service.addTask(listId: listId, title: 'a');
    final list = await (db.select(db.taskList)
          ..where((t) => t.id.equals(listId)))
        .getSingle();
    await service.deleteList(list);
    expect((await store.record('list', listId))!.deleted, isTrue);
    expect((await store.record('task', taskId))!.deleted, isTrue);
    expect((await service.watchLists().first).map((l) => l.id),
        [TodoService.defaultListId]);
  });

  test('我的一天按当天过滤并可移出', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a', myDay: true);
    await service.addTask(listId: TodoService.defaultListId, title: 'b');
    var rows = await service.watchTasks('myDay').first;
    expect(rows.map((r) => r.title).toList(), ['a']);
    await service.setMyDay(await taskRow(id), false);
    rows = await service.watchTasks('myDay').first;
    expect(rows, isEmpty);
  });

  test('拖动排序取中点 sortKey', () async {
    await service.seedDefaultList();
    final a = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final b = await service.addTask(
        listId: TodoService.defaultListId, title: 'b');
    final c = await service.addTask(
        listId: TodoService.defaultListId, title: 'c');
    await service.moveTask(
        await taskRow(c), await taskRow(a), await taskRow(b));
    expect((await taskRow(c)).sortKey, TodoService.sortGap * 3 ~/ 2);
    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    expect(rows.map((r) => r.title).toList(), ['a', 'c', 'b']);

    await service.moveTask(await taskRow(c), null, await taskRow(a));
    expect((await taskRow(c)).sortKey, TodoService.sortGap ~/ 2);
  });

  test('清单拖动取中点且可拖过 sortKey 0 的默认清单', () async {
    await service.seedDefaultList();
    final work = await service.addList('工作');
    final read = await service.addList('稍后读');
    await service.moveList(await listRow(read),
        await listRow(TodoService.defaultListId), await listRow(work));
    expect((await listRow(read)).sortKey, TodoService.sortGap ~/ 2);
    expect((await service.watchLists().first).map((l) => l.title).toList(),
        ['任务', '稍后读', '工作']);

    await service.moveList(await listRow(read), null,
        await listRow(TodoService.defaultListId));
    expect((await listRow(read)).sortKey, -1);
    expect((await service.watchLists().first).map((l) => l.title).toList(),
        ['稍后读', '任务', '工作']);

    await service.moveList(await listRow(work), null, await listRow(read));
    expect((await listRow(work)).sortKey, -2);
    await service.moveList(await listRow(TodoService.defaultListId),
        await listRow(work), await listRow(read));
    expect((await listRow(TodoService.defaultListId)).sortKey, -1);
    expect((await service.watchLists().first).map((l) => l.title).toList(),
        ['工作', '任务', '稍后读']);
  });

  test('清单拖到末尾加间隔与正区间首插减半', () async {
    await service.seedDefaultList();
    final work = await service.addList('工作');
    await service.moveList(
        await listRow(TodoService.defaultListId), await listRow(work), null);
    expect((await listRow(TodoService.defaultListId)).sortKey,
        TodoService.sortGap * 2);
    expect((await service.watchLists().first).map((l) => l.title).toList(),
        ['工作', '任务']);

    final read = await service.addList('稍后读');
    await service.moveList(await listRow(read), null, await listRow(work));
    expect((await listRow(read)).sortKey, TodoService.sortGap ~/ 2);
    expect((await service.watchLists().first).map((l) => l.title).toList(),
        ['稍后读', '工作', '任务']);
  });

  test('无到期日设置重复时补当天到期', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    await service.setRepeat(
        await taskRow(id), const RepeatRule(type: 'daily'));
    final row = await taskRow(id);
    expect(row.dueAt, service.todayMs);
    expect(RepeatRule.decode(row.repeatRule)!.type, 'daily');
  });

  test('添加附件写 blob 缓存与记录, 超 25MB 拒绝', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final bytes = Uint8List.fromList([1, 2, 3]);
    final attId = await service.addAttachment(
        taskId: id, name: 'f.bin', bytes: bytes);

    final rec = (await store.record('attachment', attId))!;
    final hash = sha256.convert(bytes).toString();
    expect(rec.deleted, isFalse);
    expect(rec.payload['taskId'], id);
    expect(rec.payload['name'], 'f.bin');
    expect(rec.payload['size'], 3);
    expect(rec.payload['blobHash'], hash);
    expect(await store.blobBytes(hash), bytes);
    expect(changes, greaterThan(0));

    expect(
        () => service.addAttachment(
            taskId: id,
            name: 'big.bin',
            bytes: Uint8List(TodoService.maxAttachmentBytes + 1)),
        throwsArgumentError);
    final atts = await service.watchAttachments(id).first;
    expect(atts.map((a) => a.name), ['f.bin']);
  });

  test('删除附件走墓碑, 删除任务级联附件墓碑', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final a1 = await service.addAttachment(
        taskId: id, name: 'x', bytes: Uint8List.fromList([1]));
    final a2 = await service.addAttachment(
        taskId: id, name: 'y', bytes: Uint8List.fromList([2]));

    final a1Row = await (db.select(db.attachment)
          ..where((a) => a.id.equals(a1)))
        .getSingle();
    await service.deleteAttachment(a1Row);
    expect((await store.record('attachment', a1))!.deleted, isTrue);
    expect(await service.watchAttachments(id).first, hasLength(1));

    await service.deleteTask(await taskRow(id));
    expect((await store.record('attachment', a2))!.deleted, isTrue);
    expect(await service.watchAttachments(id).first, isEmpty);
  });

  test('删附件即清无活引用的本地字节, 同哈希仍有活引用则保留', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: 'a');
    final bytes = Uint8List.fromList([9, 9]);
    final hash = sha256.convert(bytes).toString();
    final a1 = await service.addAttachment(
        taskId: id, name: 'x', bytes: bytes);
    final a2 = await service.addAttachment(
        taskId: id, name: 'y', bytes: bytes);
    final other = await service.addAttachment(
        taskId: id, name: 'z', bytes: Uint8List.fromList([7]));

    Future<AttachmentRow> attRow(String attId) =>
        (db.select(db.attachment)..where((a) => a.id.equals(attId)))
            .getSingle();

    await service.deleteAttachment(await attRow(a1));
    expect(await store.blobBytes(hash), bytes);

    await service.deleteAttachment(await attRow(a2));
    expect(await store.blobBytes(hash), isNull);
    expect(await store.blobBytes(sha256.convert([7]).toString()), isNotNull);

    await service.deleteAttachment(await attRow(other));
    expect(await db.select(db.blobCache).get(), isEmpty);
  });

  group('附件排序', () {
    Future<String> newTask(String title) async {
      await service.seedDefaultList();
      return service.addTask(
          listId: TodoService.defaultListId, title: title);
    }

    Future<AttachmentRow> attRow(String id) =>
        (db.select(db.attachment)..where((a) => a.id.equals(id))).getSingle();

    Future<List<String>> names(String taskId) async =>
        (await service.watchAttachments(taskId).first)
            .map((a) => a.name)
            .toList();

    Future<void> putLegacy(String taskId, String id, int at) =>
        store.upsert(SyncRecord(
          table: 'attachment',
          id: id,
          deleted: false,
          updatedAt: at,
          deviceId: 'dev-b',
          payload: {
            'taskId': taskId,
            'name': id,
            'size': 1,
            'blobHash': 'h-$id',
            'createdAt': at,
          },
        ));

    test('新附件 sortKey 递增追加末尾且 payload 带 sortKey', () async {
      final taskId = await newTask('a');
      final a = await service.addAttachment(
          taskId: taskId, name: 'a', bytes: Uint8List.fromList([1]));
      final b = await service.addAttachment(
          taskId: taskId, name: 'b', bytes: Uint8List.fromList([2]));
      expect((await attRow(a)).sortKey, TodoService.sortGap);
      expect((await attRow(b)).sortKey, TodoService.sortGap * 2);
      expect((await store.record('attachment', b))!.payload['sortKey'],
          TodoService.sortGap * 2);
      expect(await names(taskId), ['a', 'b']);
    });

    test('insertIndex 空表钳到首位, 多图连插第二位保持选择顺序', () async {
      final taskId = await newTask('a');
      final bytes = Uint8List.fromList([1]);
      await service.addAttachment(taskId: taskId, name: 'a', bytes: bytes);
      final b = await service.addAttachment(
          taskId: taskId, name: 'b', bytes: bytes);
      await service.addAttachment(taskId: taskId, name: 'c', bytes: bytes);
      final n1 = await service.addAttachment(
          taskId: taskId, name: 'n1', bytes: bytes, insertIndex: 1);
      await service.addAttachment(
          taskId: taskId, name: 'n2', bytes: bytes, insertIndex: 2);
      expect(await names(taskId), ['a', 'n1', 'n2', 'b', 'c']);
      expect((await attRow(n1)).sortKey, TodoService.sortGap * 3 ~/ 2);
      expect((await attRow(n1)).sortKey,
          lessThan((await attRow(b)).sortKey));

      final empty = await newTask('b');
      await service.addAttachment(
          taskId: empty, name: 'x', bytes: bytes, insertIndex: 1);
      expect(await names(empty), ['x']);
    });

    test('moveAttachment 中点插值与拖到首尾', () async {
      final taskId = await newTask('a');
      final bytes = Uint8List.fromList([1]);
      final a = await service.addAttachment(
          taskId: taskId, name: 'a', bytes: bytes);
      final b = await service.addAttachment(
          taskId: taskId, name: 'b', bytes: bytes);
      final c = await service.addAttachment(
          taskId: taskId, name: 'c', bytes: bytes);

      await service.moveAttachment(
          await attRow(c), await attRow(a), await attRow(b));
      expect((await attRow(c)).sortKey, TodoService.sortGap * 3 ~/ 2);
      expect(await names(taskId), ['a', 'c', 'b']);

      await service.moveAttachment(await attRow(c), null, await attRow(a));
      expect((await attRow(c)).sortKey, TodoService.sortGap ~/ 2);
      expect(await names(taskId), ['c', 'a', 'b']);

      await service.moveAttachment(await attRow(c), await attRow(b), null);
      expect((await attRow(c)).sortKey, TodoService.sortGap * 3);
      expect(await names(taskId), ['a', 'b', 'c']);
    });

    test('旧附件无 sortKey 保时间序, 插第二触发重排保序', () async {
      final taskId = await newTask('a');
      await putLegacy(taskId, 'l1', 1);
      await putLegacy(taskId, 'l2', 2);
      await putLegacy(taskId, 'l3', 3);
      expect(await names(taskId), ['l1', 'l2', 'l3']);
      expect((await attRow('l1')).sortKey, 0);

      final n = await service.addAttachment(
          taskId: taskId,
          name: 'n',
          bytes: Uint8List.fromList([9]),
          insertIndex: 1);
      expect(await names(taskId), ['l1', 'n', 'l2', 'l3']);
      expect((await attRow('l1')).sortKey, TodoService.sortGap);
      expect((await attRow(n)).sortKey, TodoService.sortGap * 3 ~/ 2);
      expect((await store.record('attachment', 'l2'))!.payload['sortKey'],
          TodoService.sortGap * 2);
    });

    test('拖到两条同键旧附件之间触发重排', () async {
      final taskId = await newTask('a');
      await putLegacy(taskId, 'l1', 1);
      await putLegacy(taskId, 'l2', 2);
      final x = await service.addAttachment(
          taskId: taskId, name: 'x', bytes: Uint8List.fromList([9]));
      expect(await names(taskId), ['l1', 'l2', 'x']);

      await service.moveAttachment(
          await attRow(x), await attRow('l1'), await attRow('l2'));
      expect(await names(taskId), ['l1', 'x', 'l2']);
      expect((await attRow('l1')).sortKey, TodoService.sortGap);
      expect((await attRow(x)).sortKey, TodoService.sortGap * 3 ~/ 2);
    });
  });

  test('删除任务与删除清单级联清掉无活引用的本地字节', () async {
    await service.seedDefaultList();
    final listId = await service.addList('杂物');
    final t1 = await service.addTask(listId: listId, title: 'a');
    final t2 = await service.addTask(listId: listId, title: 'b');
    final b1 = Uint8List.fromList([1]);
    final b2 = Uint8List.fromList([2]);
    await service.addAttachment(taskId: t1, name: 'x', bytes: b1);
    await service.addAttachment(taskId: t2, name: 'y', bytes: b2);

    await service.deleteTask(await taskRow(t1));
    expect(await store.blobBytes(sha256.convert(b1).toString()), isNull);
    expect(await store.blobBytes(sha256.convert(b2).toString()), b2);

    final listRow = await (db.select(db.taskList)
          ..where((t) => t.id.equals(listId)))
        .getSingle();
    await service.deleteList(listRow);
    expect(await db.select(db.blobCache).get(), isEmpty);
  });

  test('完成重复任务不克隆附件', () async {
    await service.seedDefaultList();
    final id = await service.addTask(
        listId: TodoService.defaultListId, title: '晨跑');
    await service.setDue(await taskRow(id), ms(2026, 1, 1));
    await service.setRepeat(await taskRow(id), const RepeatRule(type: 'daily'));
    await service.addAttachment(
        taskId: id, name: 'x', bytes: Uint8List.fromList([1]));

    await service.toggleComplete(await taskRow(id));

    final rows = await service
        .watchTasks('list', listId: TodoService.defaultListId)
        .first;
    final next = rows.firstWhere((r) => r.id != id);
    expect(await service.watchAttachments(next.id).first, isEmpty);
    expect(await service.watchAttachments(id).first, hasLength(1));
  });

  test('时间档按创建时间覆盖各视图排序且平局按 id 确定', () async {
    await service.seedDefaultList();
    Future<String> add(String title, int createdAt, {int? dueAt}) async {
      final id = await service.addTask(
          listId: TodoService.defaultListId, title: title, dueAt: dueAt);
      final rec = (await store.record('task', id))!;
      await store.upsert(SyncRecord(
          table: 'task',
          id: id,
          deleted: false,
          updatedAt: rec.updatedAt + 1,
          deviceId: rec.deviceId,
          payload: {...rec.payload, 'createdAt': createdAt}));
      return id;
    }

    final a = await add('a', 1, dueAt: ms(2026, 1, 2));
    final b = await add('b', 2, dueAt: ms(2026, 1, 1));
    final c = await add('c', 3, dueAt: ms(2026, 1, 3));
    await service.moveTask(await taskRow(c), null, await taskRow(a));
    Future<List<String>> titles(String view, {bool? createdAsc}) async {
      final rows = await service
          .watchTasks(view,
              listId: TodoService.defaultListId, createdAsc: createdAsc)
          .first;
      return rows.map((r) => r.title).toList();
    }

    expect(await titles('list'), ['c', 'a', 'b']);
    expect(await titles('list', createdAsc: true), ['a', 'b', 'c']);
    expect(await titles('list', createdAsc: false), ['c', 'b', 'a']);
    expect(await titles('planned'), ['b', 'a', 'c']);
    expect(await titles('planned', createdAsc: true), ['a', 'b', 'c']);
    expect(await titles('planned', createdAsc: false), ['c', 'b', 'a']);

    final recB = (await store.record('task', b))!;
    await store.upsert(SyncRecord(
        table: 'task',
        id: b,
        deleted: false,
        updatedAt: recB.updatedAt + 1,
        deviceId: recB.deviceId,
        payload: {...recB.payload, 'createdAt': 1}));
    final tieAsc = [a, b]..sort();
    expect(await titles('list', createdAsc: true),
        [...tieAsc.map((id) => id == a ? 'a' : 'b'), 'c']);
    expect(await titles('list', createdAsc: false),
        ['c', ...tieAsc.reversed.map((id) => id == a ? 'a' : 'b')]);
  });

  group('清单归档', () {
    Future<String> doneList({String title = '项目', int count = 2}) async {
      final id = await service.addList(title);
      for (var i = 0; i < count; i++) {
        final tid = await service.addTask(listId: id, title: 't$i');
        await service.toggleComplete(await taskRow(tid));
      }
      return id;
    }

    Future<void> forceArchivedAt(String listId, int archivedAt) async {
      final rec = (await store.record('list', listId))!;
      await store.upsert(SyncRecord(
          table: 'list',
          id: listId,
          deleted: false,
          updatedAt: rec.updatedAt + 1,
          deviceId: rec.deviceId,
          payload: {...rec.payload, 'archivedAt': archivedAt}));
    }

    test('归档条件: 全完成可归档, 空/未完成/默认/已归档拒绝', () async {
      await service.seedDefaultList();
      final id = await service.addList('项目');
      expect(await service.canArchiveList(id), isFalse);
      final tid = await service.addTask(listId: id, title: 'a');
      expect(await service.canArchiveList(id), isFalse);
      await expectLater(() async => service.archiveList(await listRow(id)),
          throwsArgumentError);
      await service.toggleComplete(await taskRow(tid));
      expect(await service.canArchiveList(id), isTrue);
      await service.archiveList(await listRow(id));
      expect((await listRow(id)).archivedAt, isNotNull);
      expect(await service.canArchiveList(id), isFalse);
      expect((await service.watchActiveLists().first).map((l) => l.id),
          isNot(contains(id)));
      expect((await service.watchArchivedLists().first).map((l) => l.id),
          contains(id));
      final dt = await service.addTask(
          listId: TodoService.defaultListId, title: 'd');
      await service.toggleComplete(await taskRow(dt));
      expect(await service.canArchiveList(TodoService.defaultListId), isFalse);
      await expectLater(
          () async => service.archiveList(await listRow(TodoService.defaultListId)),
          throwsArgumentError);
    });

    test('归档不动任务: 任务视图与搜索仍含归档清单任务', () async {
      final id = await doneList();
      await service.archiveList(await listRow(id));
      final all = await service.watchTasks('all').first;
      expect(all.where((t) => t.listId == id).length, 2);
      expect(TodoService.searchTasks(all, const [], 't0').length, 1);
    });

    test('手动恢复清 archivedAt 回侧栏, 未归档恢复无操作', () async {
      final id = await doneList();
      await service.archiveList(await listRow(id));
      await service.unarchiveList(await listRow(id));
      expect((await listRow(id)).archivedAt, isNull);
      expect((await service.watchActiveLists().first).map((l) => l.id),
          contains(id));
      final before = changes;
      await service.unarchiveList(await listRow(id));
      expect(changes, before);
    });

    test('自动恢复: 取消完成/新增任务/移入未完成任务', () async {
      final a = await doneList(title: 'a');
      await service.archiveList(await listRow(a));
      final tid =
          (await service.watchTasks('list', listId: a).first).first.id;
      await service.toggleComplete(await taskRow(tid));
      expect((await listRow(a)).archivedAt, isNull);

      final b = await doneList(title: 'b');
      await service.archiveList(await listRow(b));
      await service.addTask(listId: b, title: 'new');
      expect((await listRow(b)).archivedAt, isNull);

      final c = await doneList(title: 'c');
      await service.archiveList(await listRow(c));
      final other = await service.addList('其它');
      final mt = await service.addTask(listId: other, title: 'm');
      await service.moveToList(await taskRow(mt), c);
      expect((await listRow(c)).archivedAt, isNull);
    });

    test('重命名与拖动排序保留 archivedAt', () async {
      final id = await doneList();
      await service.archiveList(await listRow(id));
      await service.renameList(await listRow(id), '改名');
      expect((await listRow(id)).archivedAt, isNotNull);
      expect((await listRow(id)).title, '改名');
      final other = await service.addList('其它');
      await service.moveList(await listRow(id), await listRow(other), null);
      expect((await listRow(id)).archivedAt, isNotNull);
    });

    test('到期清理含等号边界: 到期级联删, 差一分钟保留, 稳定轮无操作', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final expired = await doneList(title: '到期');
      final edge = await doneList(title: '差一点');
      final fresh = await doneList(title: '新归档');
      for (final id in [expired, edge, fresh]) {
        await service.archiveList(await listRow(id));
      }
      await forceArchivedAt(expired, now - 90 * 86400000);
      await forceArchivedAt(edge, now - 90 * 86400000 + 60000);
      expect(await service.sweepArchivedLists(retentionDays: 90), 1);
      expect((await listRow(expired)).deleted, isTrue);
      final tasks = await (db.select(db.task)
            ..where((t) => t.listId.equals(expired)))
          .get();
      expect(tasks, isNotEmpty);
      expect(tasks.every((t) => t.deleted), isTrue);
      expect((await listRow(edge)).deleted, isFalse);
      expect((await listRow(edge)).archivedAt, isNotNull);
      expect((await listRow(fresh)).archivedAt, isNotNull);
      final before = changes;
      expect(await service.sweepArchivedLists(retentionDays: 90), 0);
      expect(changes, before);
    });

    test('清扫自愈: 旧设备写入未完成任务先恢复不清理, 默认清单强制不归档', () async {
      await service.seedDefaultList();
      final id = await doneList();
      await service.archiveList(await listRow(id));
      final now = DateTime.now().millisecondsSinceEpoch;
      await forceArchivedAt(id, now - 200 * 86400000);
      await store.upsert(SyncRecord(
          table: 'task',
          id: 'remote-t',
          deleted: false,
          updatedAt: now,
          deviceId: 'dev-old',
          payload: {
            'listId': id,
            'title': 'r',
            'notes': null,
            'important': false,
            'myDayOn': null,
            'dueAt': null,
            'remindAt': null,
            'repeatRule': null,
            'completedAt': null,
            'sortKey': 1,
            'createdAt': 1,
          }));
      await forceArchivedAt(TodoService.defaultListId, now - 200 * 86400000);
      expect(await service.sweepArchivedLists(retentionDays: 90), 0);
      expect((await listRow(id)).archivedAt, isNull);
      expect((await listRow(id)).deleted, isFalse);
      expect((await listRow(TodoService.defaultListId)).archivedAt, isNull);
      expect((await listRow(TodoService.defaultListId)).deleted, isFalse);
    });
  });
}
