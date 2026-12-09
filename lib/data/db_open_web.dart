import 'package:drift/wasm.dart';

import 'db.dart';

Future<AppDb> openAppDb() async {
  final result = await WasmDatabase.open(
    databaseName: 'todo',
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
  );
  return AppDb(result.resolvedExecutor);
}
