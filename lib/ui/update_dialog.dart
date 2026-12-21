import 'package:flutter/material.dart';

import '../app_version.dart';
import '../core/app_log.dart';
import '../sync/store.dart';
import '../update/update_apply.dart';
import '../update/update_checker.dart';
import '../update/update_download.dart';
import '../update/update_installer.dart';
import 'format.dart';
import 'theme.dart';

Future<void> showUpdateDialog(BuildContext context,
    {required SyncStore store, required UpdateRelease release}) {
  return showDialog<void>(
    context: context,
    builder: (_) => UpdateDialog(store: store, release: release),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.store, required this.release});

  static Future<String> Function(String path)? installOverride;

  final SyncStore store;
  final UpdateRelease release;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  String _current = '';
  bool _downloading = false;
  bool _cancelled = false;
  bool _installing = false;
  String? _installingPath;
  int _received = 0;
  int _total = 0;
  String? _error;

  SilentUpdateDownload get _silent => SilentUpdateDownload.instance;

  bool get _hasSilent => _silent.matches(widget.release) && _silent.asset != null;

  UpdateAsset? get _asset => widget.release.assetFor(updatePlatform);

  @override
  void initState() {
    super.initState();
    _total = _asset?.size ?? 0;
    _silent.addListener(_onSilent);
    loadAppVersion().then((v) {
      if (mounted) setState(() => _current = v);
    });
  }

  @override
  void dispose() {
    _silent.removeListener(_onSilent);
    super.dispose();
  }

  void _onSilent() {
    if (mounted && _silent.matches(widget.release)) setState(() {});
  }

  Future<void> _install(String path) async {
    setState(() => _installingPath = path);
    final install = UpdateDialog.installOverride ?? installUpdate;
    final result = await install(path);
    if (!mounted) return;
    setState(() => _installingPath = null);
    if (result == 'need_permission') {
      setState(() {
        _downloading = false;
        _installing = false;
        _error = '已打开系统设置，请允许「安装未知应用」后重试';
      });
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _start() async {
    final asset = _asset;
    if (asset == null || _installing) return;
    setState(() {
      _error = null;
      _installing = true;
      _installingPath = null;
    });
    try {
      if (_hasSilent) {
        if (_silent.error != null) _silent.restart();
        final path = await _silent.waitReady();
        if (!mounted) return;
        await _install(path);
        if (mounted) setState(() => _installing = false);
        return;
      }
      setState(() {
        _downloading = true;
        _cancelled = false;
        _received = 0;
      });
      final path = await downloadUpdate(asset.url, asset.name,
          onProgress: (received, total) {
        if (!mounted) return;
        setState(() {
          _received = received;
          if (total > 0) _total = total;
        });
      }, isCancelled: () => _cancelled);
      if (!mounted) return;
      await _install(path);
      if (mounted) setState(() => _installing = false);
    } catch (err) {
      logError('fail, 下载或安装更新失败, err: $err');
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _installing = false;
        _error = _cancelled
            ? null
            : err is UpdateReplaceException
                ? '替换应用被系统拒绝（${err.message}）。若弹出「App 管理」授权请允许，然后点立即更新重试；也可打开下载页手动安装'
                : '更新失败，点立即更新重试，或打开下载页';
      });
    }
  }

  Future<void> _skip() async {
    await widget.store.setMeta(updateSkippedVersionKey, widget.release.version);
    if (_hasSilent) _silent.cancel();
    logInfo('done, 已跳过版本, version: ${widget.release.version}');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final release = widget.release;
    final asset = _asset;
    final silent = _hasSilent;
    final downloading = silent ? _silent.downloading : _downloading;
    final received = silent ? _silent.received : _received;
    final total = silent && _silent.total > 0 ? _silent.total : _total;
    return AlertDialog(
      title: Text('发现新版本 v${release.version}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前版本 $_current'),
            if (total > 0) Text('更新包大小 ${fmtBytes(total)}'),
            if (downloading) ...[
              const SizedBox(height: TSpacing.md),
              LinearProgressIndicator(
                  value: total > 0 ? received / total : null),
              const SizedBox(height: TSpacing.sm),
              Text('${fmtBytes(received)} / ${fmtBytes(total)}',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
              if (_installing) ...[
                const SizedBox(height: TSpacing.sm),
                Text('下载完成后自动继续安装，可关闭窗口，下载会在后台继续',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ],
            if (silent && _silent.ready) ...[
              const SizedBox(height: TSpacing.md),
              Text('更新包已下载完成，点击立即更新直接安装',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ],
            if (_error != null) ...[
              const SizedBox(height: TSpacing.md),
              Text(_error!,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        if (!silent && _downloading)
          TextButton(
            onPressed: () {
              _cancelled = true;
              Navigator.of(context).pop();
            },
            child: const Text('取消下载'),
          )
        else ...[
          TextButton(onPressed: _skip, child: const Text('跳过此版本')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('以后再说'),
          ),
          if (asset != null)
            FilledButton(
                onPressed: _installing ? null : _start,
                child: Text(_installing
                    ? (_installingPath != null ? '正在安装…' : '下载中…')
                    : '立即更新'))
          else
            FilledButton(
              onPressed: () {
                openExternalUrl(release.pageUrl);
                Navigator.of(context).pop();
              },
              child: const Text('打开下载页'),
            ),
        ],
      ],
    );
  }
}
