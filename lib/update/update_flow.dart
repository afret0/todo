import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_version.dart';
import '../core/app_log.dart';
import '../sync/store.dart';
import '../ui/update_dialog.dart';
import 'update_checker.dart';
import 'update_download.dart';

Future<void> checkUpdateSilently(SyncStore store, BuildContext context) async {
  if (kIsWeb) return;
  final current = await loadAppVersion();
  final release = await fetchLatestRelease();
  if (release == null || !context.mounted) return;
  final skipped = await store.meta(updateSkippedVersionKey);
  if (!shouldUpdate(current, release.version, skipped)) {
    logInfo(
        'skip, 启动检查无需提醒, current: $current, latest: ${release.version}, skipped: ${skipped ?? ''}');
    return;
  }
  if (!context.mounted) return;
  logInfo('hit, 启动检查发现新版本, latest: ${release.version}');
  SilentUpdateDownload.instance.ensureStarted(release);
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    duration: const Duration(seconds: 12),
    content: Row(
      children: [
        Expanded(child: Text('发现新版本 v${release.version}')),
        TextButton(
          onPressed: () async {
            await store.setMeta(updateSkippedVersionKey, release.version);
            final silent = SilentUpdateDownload.instance;
            if (silent.matches(release)) silent.cancel();
            logInfo('done, 启动提醒里跳过版本, version: ${release.version}');
            if (context.mounted) {
              ScaffoldMessenger.of(context).hideCurrentSnackBar();
            }
          },
          child: Text('跳过', style: TextStyle(color: scheme.onSurfaceVariant)),
        ),
        TextButton(
          onPressed: () {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            showUpdateDialog(context, store: store, release: release);
          },
          child: Text('查看', style: TextStyle(color: scheme.primary)),
        ),
      ],
    ),
  ));
}

Future<void> checkUpdateManually(BuildContext context, SyncStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(
    content: Text('正在检查更新…'),
    duration: Duration(seconds: 30),
  ));
  final current = await loadAppVersion();
  final release = await fetchLatestRelease();
  messenger.hideCurrentSnackBar();
  if (!context.mounted) return;
  if (release == null) {
    messenger.showSnackBar(
        const SnackBar(content: Text('检查更新失败，请稍后重试')));
    return;
  }
  if (compareVersions(release.version, current) > 0) {
    SilentUpdateDownload.instance.ensureStarted(release);
    if (!context.mounted) return;
    await showUpdateDialog(context, store: store, release: release);
  } else {
    logInfo('done, 手动检查已是最新, current: $current');
    messenger.showSnackBar(SnackBar(content: Text('已是最新版本 $current')));
  }
}
