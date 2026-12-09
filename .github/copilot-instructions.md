# todo

对标 Microsoft To Do（微软 2027-06-30 全平台下线）的自持数据待办应用。Flutter 六端（android/ios/macos/windows/linux/web），零自建服务器：同步走 WebDAV 或 S3 兼容对象存储（阿里云 OSS/MinIO/R2 等），纯增量。包名 `com.afreto.todo`。

## 命令

- 验证：`flutter analyze && flutter test`，全绿是交付门槛。
- 本机运行：`flutter run -d macos`。
- 持久化用 drift，`SyncStore` 的 drift 实现放 `lib/data/`；schema 改动后跑 `dart run build_runner build --delete-conflicting-outputs`，不要手改 `.g.dart`。
- 收尾走全局 flutter-task-finish-pipeline；版本号以 pubspec 为单一来源。

## 同步契约（2026-12-09 用户拍板，改动必须先经用户确认）

- 布局：`devices/<deviceId>/head.json`（唯一允许覆盖写的文件）+ `seg-<12位序号>.jsonl`（不可变段）+ `baseline-<12位序号>.json`（快照）。先写段后更新 head；设备只写自己的目录，无锁、不依赖条件写。
- 段格式：JSONL 明文，每行 `{table,id,deleted,updatedAt,deviceId,payload}`；`updatedAt` Unix 毫秒；删除 = `deleted:true` tombstone，与增改同通道。deviceId 为设备 uuid，首启生成并持久化。
- 一次同步 = push（origin=本机且 `(updatedAt,id)` 严格大于 uploadCursor 的记录分批成段，每段 ≤500 条）→ pull（读各设备 head，只 GET consumedSeq 之后的缺失段，逐段推进水位）→ compactIfDue。全量读取只允许出现在 `bootstrap` 命名分支（首次打底 / 离线超窗 / 段 404）；设备发现只做 `devices/` 一层列举（WebDAV PROPFIND Depth1 / S3 ListObjectsV2 delimiter），禁止整桶枚举。
- 冲突 LWW：`updatedAt` 新者赢；同毫秒 `deviceId` 字典序大者赢（必须确定性，否则各设备收敛不一致）。
- 保留：默认 90 天、设置页可改（`SyncEngine.retentionDays`）。每 24h 压实自己的前缀：快照 = 本机 origin 的全部活记录 + 窗口内 tombstone → 写 baseline-<latestSeq> → head.baselineSeq 推进 → 删旧段。consumedSeq < baselineSeq 的设备自动 bootstrap；重建必须保留未推送的本地变更（uploadCursor 不动）。
- 触发：变更触发 + 定时兜底；防抖与轮询间隔取值需用户确认后才落。
- 范围（用户拍板）：单用户多设备，不做协作/共享；不做微软旧数据导入；附件 = 不可变 blob + 段内引用。坚果云 WebDAV 不开 CORS → web 端走 S3 后端。

## 结构与测试

- `lib/core/app_log.dart`：logInfo/logError；消息 = stage(recv/skip/hit/fail/done) + 中文说明 + 关键值，error 一律 `err: $err` 收尾。
- `lib/sync/`：record（信封+LWW）、layout（key 命名+编解码）、backend（抽象）、webdav_backend、s3_signer、s3_backend、store（SyncStore 抽象）、engine（push/pull/bootstrap/compact）。
- `test/helpers/`：MemorySyncStore、FakeBackend——ops 序列用于断言「无全量读取、先段后 head」，onGet 钩子模拟压实竞态。
- SigV4 用 AWS 官方 GET Object 示例向量测试（`test/s3_signer_test.dart`），改签名器不得改期望值。
- 后端测试用 `MockClient`，不触网；WebDAV 的 PUT 409 → 逐级 MKCOL 重试是坚果云兼容路径，保留。

## 功能语义

对齐 Microsoft To Do（用户拍板）：清单/分组、任务+步骤、我的一天（每日清空）、重要、到期/提醒、备注、重复、已完成、手动排序。UI 遵守全局 Flutter 设计语言规矩（tokens、暗色默认、列表卡片、可点击小手等）。