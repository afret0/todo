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
- 一次同步 = pull（读各设备 head，只 GET consumedSeq 之后的缺失段，逐段推进水位）→ push（origin=本机且 `(updatedAt,id)` 严格大于 uploadCursor 的记录分批成段，每段 ≤500 条）→ compactIfDue。**写之前必读**（2026-12-09 用户拍板）：先拉取合并再推送，被远端更新压过的本地旧版本不再上行。全量读取只允许出现在 `bootstrap` 命名分支（首次打底 / 离线超窗 / 段 404）；设备发现只做 `devices/` 一层列举（WebDAV PROPFIND Depth1 / S3 ListObjectsV2 delimiter），禁止整桶枚举。
- 冲突 LWW：`updatedAt` 新者赢；同毫秒 `deviceId` 字典序大者赢（必须确定性，否则各设备收敛不一致）。
- 保留：默认 90 天、设置页可改（`SyncEngine.retentionDays`）。每 24h 压实自己的前缀：快照 = 本机 origin 的全部活记录 + 窗口内 tombstone → 写 baseline-<latestSeq> → head.baselineSeq 推进 → 删旧段。consumedSeq < baselineSeq 的设备自动 bootstrap；重建必须保留未推送的本地变更（uploadCursor 不动）。
- 触发（2026-12-09 用户拍板）：变更后 2 秒防抖推送 + 5 分钟定时兜底轮询 + 手动同步。
- 范围（用户拍板）：单用户多设备，不做协作/共享；不做微软旧数据导入。坚果云 WebDAV 不开 CORS → web 端走 S3 后端。
- 附件 blob 契约（2026-12-09 用户拍板）：共享 `blobs/<sha256>` 内容寻址不可变对象（跨设备去重，覆盖写字节相同无害，是「设备只写自己目录」的唯一例外）；单文件上限 25MB。上传随 push：写段前先 `exists` 查缺、缺则从本地 blob_cache 取字节 PUTB（本机字节缺失 = push 失败游标不动，下轮重试）；tombstone 不传 blob。下载按需：点打开/另存为才 `getBytes` + sha256 校验 + 落本地缓存，pull 不自动下载。清理随 compactIfDue 每 24h：活记录引用的 blob 永不删；仅墓碑引用且最新引用超 retention 窗才删；无任何引用的孤儿首见记 `blobOrphan:<hash>` 水位、超窗才删（防他设备 push 中途竞态）；GC 失败只记日志不影响同步轮。**本地字节缓存无活引用即删（2026-12-09 用户拍板，区别于远端 90 天窗）**：`SyncStore.pruneBlobCache()`（DELETE blob_cache WHERE hash NOT IN 活附件引用）挂在 deleteAttachment/deleteTask 墓碑后与每轮同步末尾（失败只记日志）；addAttachment 的 putBlob+记录写入必须同一 db 事务，防并发清理删掉尚未入库引用的字节。**空远端保护（用户拍板）**：bootstrap 先读全部 head，全缺失则跳过重建保留本地镜像与未推送变更，禁止空 WebDAV/桶清掉本地数据。**远端丢失保护开关（2026-12-09 用户拍板，SyncConfig.lossProtect 缺省 true、旧配置无字段视为开，设置页同步区 SwitchListTile 随保存落库）**：开启时 head 还在但取齐后远端记录为零 → 跳过重建保留本地（全部墓碑过保留窗后的合法空态也会被拦，属用户选定边界「仅空或缺才拦」）；**先取齐再清库（无条件崩溃安全，不受开关控制）**：bootstrap 先把全部 baseline+段取齐解码进内存才 clearRecords，任一缺失抛错中断时本地原样——旧实现先 DELETE 全表再取基线，远端丢文件=本地空库（1.0.10 修复）。回归 sync_engine_test 五例 + sync_config_test + settings_page_test。

## 结构与测试

- `lib/core/app_log.dart`：logInfo/logError；消息 = stage(recv/skip/hit/fail/done) + 中文说明 + 关键值，error 一律 `err: $err` 收尾。
- `lib/core/file_actions.dart` 条件导入 io/web：pickAttachments（file_picker 13.x 静态 API `pickFiles()`/`saveFile(fileName:,bytes:)`，取消 = 空列表/null）、openAttachment（mac 沙盒走 MethodChannel `todo/file` NSWorkspace.open——open_filex 桌面用 Process.start 在沙盒内会被拒；其余 io 平台 open_filex，临时文件放 temp/attachments/<hash>/<name>；web = blob 下载）、saveAttachmentAs（null=取消静默 / true=已保存 toast / 抛错=保存失败）。TaskDetailPage 构造器 pickFiles/openFile/saveFileAs 三个测试缝。
- `lib/sync/`：record（信封+LWW）、layout（key 命名+编解码+blobKey）、backend（抽象，含 exists/getBytes/putBytes/listBlobs 二进制面）、webdav_backend（exists=PROPFIND Depth0；listBlobs=Depth1 取文件）、s3_signer、s3_backend（exists=HEAD；listBlobs=ListObjectsV2 Contents）、store（SyncStore 抽象，含 blobBytes/putBlob）、engine（pull/push/bootstrap/compact + _uploadBlobs/_collectBlobs）。
- `lib/data/`：db.dart（drift 八表：五实体 + blob_cache(hash,bytes) 本地附件字节缓存（io/web 同一实现，不参与同步、clearRecords 不清、无活引用即删 pruneBlobCache）+ sync_meta + device_watermark；schemaVersion 2，v1 迁移只建 blob_cache）。**SQL 列名是 snake_case（drift 默认映射），raw SQL 必须写 updated_at/origin_device 等；wire payload 保持 camelCase**，两套名字在 drift_store 里映射。db_open 条件导入：io 用 Application Support/todo.sqlite；web 用 WasmDatabase + web/ 下 sqlite3.wasm、drift_worker.js（从 drift 同版本 release 下载，升级 drift 要同步换资产）。
- `lib/state/`：sync_config（JSON 存 sync_meta 'syncConfig'，凭据明文存本机库）、sync_controller（deviceId 首启 uuid 持久化；手动 syncNow + 5 分钟轮询 + markLocalChanged 2 秒防抖；syncing 防重入；backendFactory 可注入供测试；ensureBlob(hash) 按需下载：缓存命中直返、未配置抛错、下载后 sha256 校验落缓存、同 hash 在途去重）。
- `lib/data/todo_service.dart`：全部 CRUD 的唯一入口，每个变更 = `store.upsert(SyncRecord)` + `onChanged()`（接 controller.markLocalChanged），禁止绕过它直接写库。默认清单固定 id `default`、标题「任务」（多设备收敛，不 uuid）；排序 sortGap=1024 中点插值；我的一天 = `myDayOn == 本地当天零点毫秒`（天然每日清空，无定时任务）；重复规则 JSON `{type,interval,weekdays}`（daily/weekly/monthly/yearly，月末钳制），完成重复任务克隆下一次（到期/提醒同 delta 推进、步骤重置未完成、myDayOn 清空、**附件不克隆**——用户拍板）；删除任务/清单级联步骤/附件/任务 tombstone。附件：addAttachment(taskId,name,bytes)（>25MB 抛 ArgumentError、sha256 内容寻址、先 putBlob 再写记录）、deleteAttachment tombstone、watchAttachments/watchCachedBlobHashes。
- `lib/ui/`：theme.dart（TSpacing/TRadius/TLayout/TMotion tokens + buildTodoTheme 暗色 teal + CJK fallback，UI 一律走 tokens；AppBarTheme.actionsPadding 右 sm——M3 默认 EdgeInsets.zero，去掉会让顶栏图标贴窗口右缘，widget_test 有右边距回归测试）、home_page（侧栏智能视图 myDay/important/planned/all + 清单列表，≥900 固定侧栏否则 Drawer；任务卡片 + 已完成折叠分组 + 添加输入框提交后保留焦点；清单/我的一天视图可拖动排序，桌面 drag handle、移动长按；同步结果 SnackBar，无中文 tooltip，桌面 Cmd/Ctrl+, 开设置）、task_detail_page（标题/备注 500ms 防抖 + 3s maxWait + 失焦即存；步骤内联编辑；到期/提醒/重复/移动清单/删除；附件区 = 文件行(图标+名+大小+未缓存 cloud 图标/下载中 spinner) + 「添加附件」行，点击行 = ensureBlob 后系统打开，右键/长按菜单 = 打开/另存为/删除(删除先确认)；Esc 先 flush 再关；远端删除自动关页）、settings_page（后端表单 + 保留天数，Esc 关闭）、format.dart（日期/字节大小展示）。编辑字段外部刷新仅在失焦时写 controller（IME 安全）。
- `lib/update/` + `lib/app_version.dart`：静默更新（照 onenote 先例，公开仓 GitHub releases 渠道）。update_checker（`afret0/todo` latest API、三段版本比较、`shouldUpdate` 跳过版本只压住该版本、`assetFor` mac=.dmg/android=.apk/windows=_windows.zip，linux/web 无匹配降级打开发布页）、update_download（`SilentUpdateDownload` 后台静默下载不阻塞 UI、同大小已下载复用、generation 防竞态）、update_flow（启动 post-frame 检查 + 设置页手动检查，跳过版本存 sync_meta `updateSkippedVersion`）、update_installer 条件导入（io mac dmg 挂载拷出替换 / android MethodChannel `todo/update` installApk+FileProvider / windows zip；web/stub 降级；downloadUpdate 三端签名带 idleTimeout 默认 30s，正文流停滞报错删半截文件可重试——照 rssReader 先例，守卫 test/update/update_installer_io_test.dart 真 socket 停滞测试）、ui/update_dialog（下载完成手动「立即更新」确认）。当前版本读 `pubspec.yaml` asset（`loadAppVersion`）。
- `tool/gen_icons.py`：像素 logo 单一真源 `assets/logo_source.png`（1254²，NEAREST），生成 mac/android/web/windows 全端图标 + `assets/logo.png`。**源已是透明圆角成品（shaped，四角 alpha=0，如青绿描边+深底环状 logo）时跳过二次圆角**，否则 mac r185/logo r113 会裁切描边角；full-bleed 源才走标准圆角。改 logo 后必须重跑且核验 mac1024 半透明像素=0。
- 平台基建：macos 两份 entitlements 均已加 network.client；android main/AndroidManifest.xml 已声明 INTERNET（release 必需，模板只给 debug）+ REQUEST_INSTALL_PACKAGES + FileProvider（authority `${applicationId}.update_provider`，res/xml/update_file_paths.xml cache-path）；MainActivity MethodChannel `todo/update`（installApk 无权限时跳系统设置回 `need_permission`、openUrl）。
- `test/helpers/`：MemorySyncStore、FakeBackend——ops 序列用于断言「无全量读取、先段后 head」，onGet 钩子模拟压实竞态。widget 测试用真 `NativeDatabase.memory()`，init/首帧等真实异步包 `tester.runAsync`；**树上有活 drift 流订阅时写库必须在 fake zone 直接 await（runAsync 内写库会毒化该窗口后续读操作致 0% CPU 挂死，1.0.11 实测），写后 runAsync 短延时 + 两帧 pump 再断言**；teardown（controller.dispose → pump 20ms → db.close）在测试体内。
- SigV4 用 AWS 官方 GET Object 示例向量测试（`test/s3_signer_test.dart`），改签名器不得改期望值。
- 后端测试用 `MockClient`，不触网；WebDAV 的 PUT 409 → 逐级 MKCOL 重试是坚果云兼容路径，保留。

## 功能语义

对齐 Microsoft To Do（用户拍板）：清单/分组、任务+步骤、我的一天（每日清空）、重要、到期/提醒、备注、重复、已完成、手动排序。UI 遵守全局 Flutter 设计语言规矩（tokens、暗色默认、列表卡片、可点击小手等）。

已实现（1.0.6）：清单 CRUD、任务+步骤 CRUD、我的一天/重要/到期/重复/备注/已完成/手动排序、重复间隔固定 1（自定义间隔未做）、中性双主题+柔光背景填充设置、像素 logo 全端图标、同步禁根目录自动 /todo、静默更新（GitHub releases，mac dmg/android apk/windows zip 应用内安装，启动检查+手动检查+跳过版本+后台静默下载+手动安装确认）、附件（任意类型多选、25MB 上限、内容寻址 blob 同步、按需下载、打开/另存为/删除、孤儿 blob 超窗清理、空远端保护）、打开位置记忆（AppState view/listId 存本机 sync_meta uiView/uiListId，每设备独立不同步；重启恢复视图/清单，只记手动打开，清单被删含远端删除回落我的一天并清记忆）。待做：本地通知提醒（flutter_local_notifications）、搜索、分组 UI、内置 CJK 字体。