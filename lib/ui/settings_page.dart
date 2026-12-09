import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/sync_config.dart';
import '../state/sync_controller.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final SyncController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _webdavUrl;
  late final TextEditingController _webdavUser;
  late final TextEditingController _webdavPass;
  late final TextEditingController _s3Endpoint;
  late final TextEditingController _s3Bucket;
  late final TextEditingController _s3Region;
  late final TextEditingController _s3Ak;
  late final TextEditingController _s3Sk;
  late final TextEditingController _s3Prefix;
  late final TextEditingController _retention;
  late String _backend;
  late bool _pathStyle;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final c = widget.controller.config;
    _backend = c?.backend ?? 'webdav';
    _pathStyle = c?.s3PathStyle ?? false;
    _webdavUrl = TextEditingController(text: c?.webdavUrl ?? '');
    _webdavUser = TextEditingController(text: c?.webdavUser ?? '');
    _webdavPass = TextEditingController(text: c?.webdavPass ?? '');
    _s3Endpoint = TextEditingController(text: c?.s3Endpoint ?? '');
    _s3Bucket = TextEditingController(text: c?.s3Bucket ?? '');
    _s3Region = TextEditingController(text: c?.s3Region ?? '');
    _s3Ak = TextEditingController(text: c?.s3AccessKey ?? '');
    _s3Sk = TextEditingController(text: c?.s3SecretKey ?? '');
    _s3Prefix = TextEditingController(text: c?.s3Prefix ?? 'todo/');
    _retention = TextEditingController(text: '${c?.retentionDays ?? 90}');
  }

  @override
  void dispose() {
    for (final c in [
      _webdavUrl,
      _webdavUser,
      _webdavPass,
      _s3Endpoint,
      _s3Bucket,
      _s3Region,
      _s3Ak,
      _s3Sk,
      _s3Prefix,
      _retention,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final retention = int.tryParse(_retention.text.trim());
    String? problem;
    if (retention == null || retention < 1) {
      problem = '保留天数需为正整数';
    } else if (_backend == 'webdav' && _webdavUrl.text.trim().isEmpty) {
      problem = 'WebDAV 地址不能为空';
    } else if (_backend == 's3' &&
        (_s3Endpoint.text.trim().isEmpty ||
            _s3Bucket.text.trim().isEmpty ||
            _s3Region.text.trim().isEmpty)) {
      problem = 'S3 endpoint/bucket/region 不能为空';
    }
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    setState(() => _saving = true);
    await widget.controller.saveConfig(SyncConfig(
      backend: _backend,
      webdavUrl: _webdavUrl.text.trim(),
      webdavUser: _webdavUser.text.trim(),
      webdavPass: _webdavPass.text,
      s3Endpoint: _s3Endpoint.text.trim(),
      s3Bucket: _s3Bucket.text.trim(),
      s3Region: _s3Region.text.trim(),
      s3AccessKey: _s3Ak.text.trim(),
      s3SecretKey: _s3Sk.text,
      s3Prefix: _s3Prefix.text.trim(),
      s3PathStyle: _pathStyle,
      retentionDays: retention!,
    ));
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('设置')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              DropdownButtonFormField<String>(
                initialValue: _backend,
                items: const [
                  DropdownMenuItem(
                      value: 'webdav', child: Text('WebDAV（坚果云等）')),
                  DropdownMenuItem(
                      value: 's3', child: Text('S3 兼容（OSS/MinIO/R2）')),
                ],
                onChanged: (v) => setState(() => _backend = v ?? 'webdav'),
                decoration: const InputDecoration(labelText: '同步后端'),
              ),
              const SizedBox(height: 16),
              if (_backend == 'webdav') ...[
                _field(_webdavUrl,
                    'WebDAV 地址（含目录，如 https://dav.jianguoyun.com/dav/todo/）'),
                _field(_webdavUser, '账号'),
                _field(_webdavPass, '密码', obscure: true),
              ] else ...[
                _field(_s3Endpoint,
                    'Endpoint（如 https://oss-cn-beijing.aliyuncs.com）'),
                _field(_s3Bucket, 'Bucket'),
                _field(_s3Region, 'Region'),
                _field(_s3Ak, 'AccessKey'),
                _field(_s3Sk, 'SecretKey', obscure: true),
                _field(_s3Prefix, '前缀（如 todo/）'),
                SwitchListTile(
                  value: _pathStyle,
                  mouseCursor: WidgetStateMouseCursor.clickable,
                  onChanged: (v) => setState(() => _pathStyle = v),
                  title: const Text('path-style（MinIO 等自建）'),
                ),
              ],
              _field(_retention, '保留天数（离线超窗自动重建）', number: true),
              const SizedBox(height: 24),
              FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('保存')),
              const SizedBox(height: 16),
              if (widget.controller.deviceId != null)
                SelectableText('设备号：${widget.controller.deviceId}',
                    style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label,
      {bool obscure = false, bool number = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        obscureText: obscure,
        keyboardType: number ? TextInputType.number : null,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}
