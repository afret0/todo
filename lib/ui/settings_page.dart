import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/swipe_back.dart';
import '../data/bg_theme.dart';
import '../state/app_state.dart';
import '../state/sync_config.dart';
import '../state/sync_controller.dart';
import '../update/update_flow.dart';
import 'brand_mark.dart';
import 'shell_background.dart';
import 'theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage(
      {super.key, required this.controller, required this.appState});

  final SyncController controller;
  final AppState appState;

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
  late bool _lossProtect;
  bool _webdavPassVisible = false;
  bool _s3SkVisible = false;
  bool _saving = false;
  String? _version;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    final c = widget.controller.config;
    _backend = c?.backend ?? 'webdav';
    _pathStyle = c?.s3PathStyle ?? false;
    _lossProtect = c?.lossProtect ?? true;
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
    rootBundle.loadString('pubspec.yaml').then((raw) {
      final m = RegExp(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)', multiLine: true)
          .firstMatch(raw);
      if (mounted && m != null) {
        setState(() => _version = m.group(1));
      }
    });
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
    final normalized = normalizeSyncConfig(SyncConfig(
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
      lossProtect: _lossProtect,
    ));
    _webdavUrl.text = normalized.webdavUrl;
    _s3Prefix.text = normalized.s3Prefix;
    await widget.controller.saveConfig(normalized);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBackScope(
        onBack: () => Navigator.of(context).maybePop(),
        child: _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('设置'),
          leading: Semantics(
            button: true,
            label: '返回',
            child: IconButton(
              tooltip: '',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
            ),
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth >= TLayout.wideBreakpoint;
            final appearance = _appearanceCard();
            final sync = _syncCard();
            final about = _aboutCard();
            final content = wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                        child: Column(children: [appearance, about])),
                    const SizedBox(width: TSpacing.lg),
                    Expanded(child: Column(children: [sync])),
                  ])
                : Column(children: [appearance, sync, about]);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(TSpacing.lg),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: wide ? 1040 : TLayout.formWidth),
                  child: content,
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: TSpacing.lg),
      child: Padding(
        padding: const EdgeInsets.all(TSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: TSpacing.md),
          ...children,
        ]),
      ),
    );
  }

  Widget _appearanceCard() {
    return _section('外观', [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: app.dark,
        mouseCursor: WidgetStateMouseCursor.clickable,
        onChanged: (v) => app.setDark(v),
        title: const Text('深色模式'),
      ),
      _pickerRow('背景主题', app.theme?.name ?? '不使用', _pickBgTheme),
      _pickerRow('背景范围', _scopeLabel(), _pickBgScope),
      _pickerRow('背景形状', _shapesLabel(), _pickBgShapes),
      _pickerRow('字体', TFonts.label(app.fontFamily), _pickFontFamily),
      _pickerRow('字号', '${app.fontScale}%', _pickFontScale),
      _pickerRow(
          '任务字号',
          app.taskFontScale == null ? '跟随全局' : '${app.taskFontScale}%',
          () => _pickFontScale(task: true)),
      _pickerRow(
          '标题最多行数', '${app.taskTitleLines} 行', _pickTaskTitleLines),
    ]);
  }

  Future<void> _pickFontFamily() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('字体'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final id in TFonts.presetIds) _fontOption(id),
          ]),
        ),
      ),
    );
    if (picked != null) {
      await app.setFontFamily(picked);
    }
  }

  Widget _fontOption(String id) {
    final scheme = Theme.of(context).colorScheme;
    final chain = TFonts.chainOf(id);
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      borderRadius: BorderRadius.circular(TRadius.sm),
      onTap: () => Navigator.pop(context, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: TSpacing.sm, vertical: TSpacing.sm),
        child: Row(children: [
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(TFonts.label(id)),
                  Text('任务 Todo 0123',
                      style: TextStyle(
                          fontFamily:
                              id == TFonts.system ? null : chain.first,
                          fontFamilyFallback: chain,
                          color: scheme.onSurfaceVariant)),
                ]),
          ),
          if (app.fontFamily == id)
            Icon(Icons.check, size: 18, color: scheme.primary),
        ]),
      ),
    );
  }

  Future<void> _pickFontScale({bool task = false}) async {
    var value =
        (task ? app.effectiveTaskFontScale : app.fontScale).toDouble();
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final baseSize =
              theme.textTheme.bodyMedium!.fontSize! / (app.fontScale / 100);
          return AlertDialog(
            title: Text(task ? '任务字号' : '字号'),
            content: SizedBox(
              width: 380,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    task
                        ? '任务标题、备注与步骤的文字大小，未设置时跟随全局字号'
                        : '整个界面文字等比缩放，100% 为标准大小',
                    style: const TextStyle(fontSize: 12)),
                const SizedBox(height: TSpacing.md),
                Text('${value.round()}%',
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w600)),
                Slider(
                  value: value,
                  min: AppState.fontScaleMin.toDouble(),
                  max: AppState.fontScaleMax.toDouble(),
                  divisions: (AppState.fontScaleMax - AppState.fontScaleMin) ~/
                      AppState.fontScaleStep,
                  label: '${value.round()}%',
                  onChanged: (v) => setDialogState(() => value = v),
                  onChangeEnd: (v) => task
                      ? app.setTaskFontScale(v.round())
                      : app.setFontScale(v.round()),
                ),
                Text('任务 Todo 0123',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontSize: baseSize * value / 100)),
              ]),
            ),
            actions: [
              if (task)
                TextButton(
                  onPressed: () {
                    app.setTaskFontScale(null);
                    Navigator.pop(context);
                  },
                  child: const Text('跟随全局'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _pickTaskTitleLines() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('标题最多行数'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Padding(
                padding: EdgeInsets.only(bottom: TSpacing.sm),
                child: Text('任务卡标题超出后截断加 …，编辑时仍显示全文',
                    style: TextStyle(fontSize: 12)),
              ),
              for (var n = AppState.taskTitleLinesMin;
                  n <= AppState.taskTitleLinesMax;
                  n++)
                _linesOption(n),
            ]),
          ),
        ),
      ),
    );
    if (picked != null) {
      await app.setTaskTitleLines(picked);
    }
  }

  Widget _linesOption(int n) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      borderRadius: BorderRadius.circular(TRadius.sm),
      onTap: () => Navigator.pop(context, n),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: TSpacing.sm, vertical: TSpacing.sm),
        child: Row(children: [
          Expanded(child: Text('$n 行')),
          if (app.taskTitleLines == n)
            Icon(Icons.check, size: 18, color: scheme.primary),
        ]),
      ),
    );
  }

  String _scopeLabel() {
    switch (app.scope) {
      case AppState.bgScopeEmpty:
        return '仅空态';
      default:
        return '全部区域';
    }
  }

  String _shapesLabel() {
    if (app.shapes.isEmpty) {
      return '不使用';
    }
    if (app.shapes.length == shellBgShapeKinds.length) {
      return '全部';
    }
    return '${app.shapes.length} 种';
  }

  Widget _pickerRow(String label, String value, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: TSpacing.sm),
      child: Row(children: [
        Expanded(child: Text(label)),
        Text(value, style: TextStyle(color: scheme.onSurfaceVariant)),
        const SizedBox(width: TSpacing.md),
        OutlinedButton(onPressed: onTap, child: const Text('选择…')),
      ]),
    );
  }

  Future<void> _pickBgTheme() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('背景主题'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _bgThemeOption(shellBgNone, '不使用', null),
                for (final theme in shellBgThemes)
                  _bgThemeOption(theme.id, theme.name, theme),
                _bgThemeOption(shellBgRandom, '随机生成', app.randomTheme,
                    hint: '点击换新，每次启动自动重随', onTap: () async {
                  await app.randomize();
                  setDialogState(() {});
                }),
              ]),
            ),
          ),
        ),
      ),
    );
    if (picked != null) {
      await app.setTheme(picked);
    }
  }

  Widget _bgThemeOption(String id, String name, ShellBgTheme? theme,
      {String? hint, VoidCallback? onTap}) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      borderRadius: BorderRadius.circular(TRadius.sm),
      onTap: onTap ?? () => Navigator.pop(context, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: TSpacing.sm, vertical: TSpacing.sm),
        child: Row(children: [
          Container(
            width: 64,
            height: 40,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(TRadius.sm),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(TRadius.sm),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: theme == null
                ? (id == shellBgRandom
                    ? Icon(Icons.casino_outlined,
                        size: 18, color: scheme.onSurfaceVariant)
                    : null)
                : ShellBackground(theme: theme),
          ),
          const SizedBox(width: TSpacing.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name),
              if (hint != null)
                Text(hint,
                    style: TextStyle(
                        fontSize: 12, color: scheme.onSurfaceVariant)),
            ]),
          ),
          if (app.themeId == id)
            Icon(Icons.check, size: 18, color: scheme.primary),
        ]),
      ),
    );
  }

  Future<void> _pickBgScope() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('背景范围'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final option in const [
              (AppState.bgScopeFull, '全部区域', '侧栏与卡间间隙透出图案，卡片保持实色'),
              (AppState.bgScopeEmpty, '仅空态', '仅没有任务时透出，其余全部实色'),
            ])
              _scopeOption(option.$1, option.$2, option.$3),
          ]),
        ),
      ),
    );
    if (picked != null) {
      await app.setScope(picked);
    }
  }

  Widget _scopeOption(String id, String name, String hint) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      borderRadius: BorderRadius.circular(TRadius.sm),
      onTap: () => Navigator.pop(context, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: TSpacing.sm, vertical: TSpacing.sm),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name),
              Text(hint,
                  style:
                      TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ]),
          ),
          if (app.scope == id)
            Icon(Icons.check, size: 18, color: scheme.primary),
        ]),
      ),
    );
  }

  Future<void> _pickBgShapes() async {
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('背景形状'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final kind in shellBgShapeKinds)
                  CheckboxListTile(
                    dense: true,
                    value: app.shapes.contains(kind.id),
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    title: Text(kind.name),
                    onChanged: (v) async {
                      final next = {...app.shapes};
                      if (v == true) {
                        next.add(kind.id);
                      } else {
                        next.remove(kind.id);
                      }
                      await app.setShapes(next);
                      setDialogState(() {});
                    },
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _syncCard() {
    return _section('同步', [
      DropdownButtonFormField<String>(
        initialValue: _backend,
        items: const [
          DropdownMenuItem(value: 'webdav', child: Text('WebDAV')),
          DropdownMenuItem(
              value: 's3', child: Text('S3 兼容（OSS/MinIO/R2）')),
        ],
        onChanged: (v) => setState(() => _backend = v ?? 'webdav'),
        decoration: const InputDecoration(labelText: '同步后端'),
      ),
      const SizedBox(height: TSpacing.lg),
      if (_backend == 'webdav') ...[
        _field(_webdavUrl,
            'WebDAV 地址（含目录，如 https://dav.example.com/todo/）'),
        _field(_webdavUser, '账号'),
        _field(_webdavPass, '密码',
            obscure: !_webdavPassVisible,
            onToggleVisibility: () => setState(
                () => _webdavPassVisible = !_webdavPassVisible)),
      ] else ...[
        _field(_s3Endpoint, 'Endpoint（如 https://oss.example.com）'),
        _field(_s3Bucket, 'Bucket'),
        _field(_s3Region, 'Region'),
        _field(_s3Ak, 'AccessKey'),
        _field(_s3Sk, 'SecretKey',
            obscure: !_s3SkVisible,
            onToggleVisibility: () =>
                setState(() => _s3SkVisible = !_s3SkVisible)),
        _field(_s3Prefix, '前缀（如 todo/）'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _pathStyle,
          mouseCursor: WidgetStateMouseCursor.clickable,
          onChanged: (v) => setState(() => _pathStyle = v),
          title: const Text('path-style（MinIO 等自建）'),
        ),
      ],
      _field(_retention, '保留天数（离线超窗自动重建）', number: true),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _lossProtect,
        mouseCursor: WidgetStateMouseCursor.clickable,
        onChanged: (v) => setState(() => _lossProtect = v),
        title: const Text('远端丢失保护'),
        subtitle: const Text('远端疑似丢数据（记录为空或文件缺失）时绝不清空本地；'
            '关闭后按远端原样重建'),
      ),
      const SizedBox(height: TSpacing.lg),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
            onPressed: _saving ? null : _save, child: const Text('保存')),
      ),
      const SizedBox(height: TSpacing.md),
      if (widget.controller.deviceId != null)
        SelectableText('设备号：${widget.controller.deviceId}',
            style: Theme.of(context).textTheme.bodySmall),
    ]);
  }

  Widget _aboutCard() {
    final scheme = Theme.of(context).colorScheme;
    return _section('关于', [
      Row(children: [
        const BrandMark(size: 56),
        const SizedBox(width: TSpacing.lg),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Todo',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          Text(_version == null ? '…' : 'v$_version',
              style: TextStyle(color: scheme.onSurfaceVariant)),
        ]),
      ]),
      const SizedBox(height: TSpacing.md),
      InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        onTap: () => checkUpdateManually(context, widget.controller.store),
        borderRadius: BorderRadius.circular(TRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: TSpacing.sm, vertical: TSpacing.sm),
          child: Row(children: [
            Icon(Icons.system_update_outlined,
                size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: TSpacing.md),
            const Expanded(child: Text('检查更新')),
            Icon(Icons.chevron_right, size: 18, color: scheme.onSurfaceVariant),
          ]),
        ),
      ),
    ]);
  }

  Widget _field(TextEditingController c, String label,
      {bool obscure = false,
      bool number = false,
      VoidCallback? onToggleVisibility}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: TSpacing.md),
      child: TextField(
        controller: c,
        obscureText: obscure,
        keyboardType: number ? TextInputType.number : null,
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: onToggleVisibility == null
              ? null
              : Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  child: IconButton(
                    tooltip: '',
                    onPressed: onToggleVisibility,
                    icon: Icon(obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined),
                  ),
                ),
        ),
      ),
    );
  }
}