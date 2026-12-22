import 'package:drift/drift.dart';

part 'db.g.dart';

@DataClassName('ListGroupRow')
class ListGroup extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  IntColumn get sortKey => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get originDevice => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'list_group';
}

@DataClassName('TaskListRow')
class TaskList extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get groupId => text().nullable()();
  IntColumn get archivedAt => integer().nullable()();
  IntColumn get sortKey => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get originDevice => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'task_list';
}

@DataClassName('TaskRow')
class Task extends Table {
  TextColumn get id => text()();
  TextColumn get listId => text()();
  TextColumn get title => text()();
  TextColumn get notes => text().nullable()();
  BoolColumn get important => boolean().withDefault(const Constant(false))();
  IntColumn get myDayOn => integer().nullable()();
  IntColumn get dueAt => integer().nullable()();
  IntColumn get remindAt => integer().nullable()();
  TextColumn get repeatRule => text().nullable()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get sortKey => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get originDevice => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'task';
}

@DataClassName('StepRow')
class Step extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()();
  TextColumn get parentStepId => text().nullable()();
  TextColumn get title => text()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get sortKey => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get originDevice => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'step';
}

@DataClassName('AttachmentRow')
class Attachment extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()();
  TextColumn get name => text()();
  IntColumn get size => integer()();
  TextColumn get blobHash => text()();
  IntColumn get sortKey => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get originDevice => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'attachment';
}

@DataClassName('BlobCacheEntry')
class BlobCache extends Table {
  TextColumn get hash => text()();
  BlobColumn get bytes => blob()();

  @override
  Set<Column> get primaryKey => {hash};

  @override
  String get tableName => 'blob_cache';
}

@DataClassName('SyncMetaEntry')
class SyncMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};

  @override
  String get tableName => 'sync_meta';
}

@DataClassName('DeviceWatermarkEntry')
class DeviceWatermark extends Table {
  TextColumn get device => text()();
  IntColumn get seq => integer()();

  @override
  Set<Column> get primaryKey => {device};

  @override
  String get tableName => 'device_watermark';
}

@DriftDatabase(tables: [
  ListGroup,
  TaskList,
  Task,
  Step,
  Attachment,
  BlobCache,
  SyncMeta,
  DeviceWatermark
])
class AppDb extends _$AppDb {
  AppDb(super.e);

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(blobCache);
          }
          if (from < 3) {
            await m.addColumn(step, step.parentStepId);
          }
          if (from < 4) {
            await m.addColumn(attachment, attachment.sortKey);
          }
          if (from < 5) {
            await m.addColumn(taskList, taskList.archivedAt);
          }
        },
      );
}
