import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../core/clipboard_image.dart';
import '../core/file_actions.dart';
import '../core/file_drop.dart';
import '../core/image_copy.dart';
import '../core/image_paste.dart';
import '../core/quick_save.dart';
import '../core/share_images.dart';
import '../data/db.dart';
import '../data/todo_service.dart';
import '../state/app_state.dart';
import '../state/sync_controller.dart';
import '../update/update_flow.dart';
import 'archived_lists_page.dart';
import 'brand_mark.dart';
import 'format.dart';
import 'image_gallery_page.dart';
import 'image_menu.dart';
import 'image_preview_controller.dart';
import 'settings_page.dart';
import 'shell_background.dart';
import 'task_detail_page.dart';
import 'theme.dart';

bool get _useAlbumImagePicker =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class HomePage extends StatefulWidget {
  const HomePage(
      {super.key,
      required this.controller,
      required this.service,
      required this.appState,
      this.readClipboardImage,
      this.pickImages,
      this.pickFiles,
      this.quickSave,
      this.copyImage,
      this.saveFileAs,
      this.openImagePreview});

  final SyncController controller;
  final TodoService service;
  final AppState appState;
  final ReadClipboardImageFn? readClipboardImage;
  final PickAttachmentsFn? pickImages;
  final PickAttachmentsFn? pickFiles;
  final QuickImageSaveFn? quickSave;
  final WriteClipboardImageFn? copyImage;
  final SaveAttachmentAsFn? saveFileAs;
  final VoidCallback? openImagePreview;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static const _smartViews = [
    ('myDay', '我的一天', Icons.wb_sunny_outlined),
    ('important', '重要', Icons.star_outline),
    ('planned', '计划内', Icons.calendar_today_outlined),
    ('all', '任务', Icons.home_outlined),
  ];

  late String _view;
  late String? _listId;
  bool _listMissingCheckPending = false;
  StreamSubscription<List<TaskListRow>>? _listsSub;
  StreamSubscription<List<TaskRow>>? _tasksSub;
  List<TaskRow> _allTasks = const [];
  List<TaskListRow> _lists = const [];
  Map<String, bool> _archivable = const {};
  int _archivedCount = 0;
  StreamSubscription<Map<String, List<AttachmentRow>>>? _taskImagesSub;
  StreamSubscription<Set<String>>? _cachedHashesSub;
  Map<String, List<AttachmentRow>> _taskImages = const {};
  Set<String> _cachedHashes = const {};
  final Set<String> _thumbTried = {};
  bool _showCompleted = false;
  final _addController = TextEditingController();
  final _addFocus = FocusNode();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _homeFocus = FocusNode();
  bool _searchActive = false;
  StreamSubscription<List<StepRow>>? _stepsSub;
  List<StepRow> _allSteps = const [];
  Map<String, String> _listTitles = const {};
  final List<PickedAttachment> _stagedImages = [];
  String? _stagedView;
  String? _stagedListId;
  bool _pickingImages = false;
  bool _thumbMenuActing = false;
  String? _seenError;
  int? _seenSyncAt;
  String? _hoverListId;
  String? _activeDetailTaskId;
  UpdateCheckLoop? _updateLoop;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.syncNow(trigger: '前台');
    }
  }

  TodoService get service => widget.service;

  @override
  void initState() {
    super.initState();
    _view = widget.appState.view;
    _listId = widget.appState.listId;
    _seenSyncAt = widget.controller.lastSyncAt;
    widget.controller.addListener(_syncListener);
    _addFocus.addListener(_onAddFocusChanged);
    ShareImages.install(_onSharedImages);
    _listsSub = service.watchLists().listen(_onListsChanged);
    _tasksSub = service.watchTasks('all').listen((rows) {
      if (mounted) {
        _allTasks = rows;
        _recomputeArchivable(_lists);
      }
    });
    _taskImagesSub = service.watchTaskImages().listen((m) {
      if (mounted) {
        setState(() => _taskImages = m);
      }
    });
    _cachedHashesSub = service.watchCachedBlobHashes().listen((s) {
      if (mounted) {
        setState(() => _cachedHashes = s);
      }
    });
    _stepsSub = service.watchAllSteps().listen((rows) {
      if (mounted) {
        setState(() => _allSteps = rows);
      }
    });
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      const MethodChannel('todo/app_active').setMethodCallHandler((call) async {
        if (call.method == 'active') {
          widget.controller.syncNow(trigger: '前台');
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        checkUpdateSilently(widget.controller.store, context);
        widget.controller.syncNow(trigger: '启动');
      }
    });
    _updateLoop = UpdateCheckLoop(
      store: widget.controller.store,
      contextOf: () => mounted ? context : null,
    )..start();
  }

  @override
  void dispose() {
    ShareImages.uninstall();
    _updateLoop?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      const MethodChannel('todo/app_active').setMethodCallHandler(null);
    }
    widget.controller.removeListener(_syncListener);
    _addFocus.removeListener(_onAddFocusChanged);
    _listsSub?.cancel();
    _tasksSub?.cancel();
    _taskImagesSub?.cancel();
    _cachedHashesSub?.cancel();
    _stepsSub?.cancel();
    _addController.dispose();
    _addFocus.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _homeFocus.dispose();
    super.dispose();
  }

  void _recomputeArchivable(List<TaskListRow> lists) {
    final counts = <String, int>{};
    final incomplete = <String>{};
    for (final t in _allTasks) {
      counts[t.listId] = (counts[t.listId] ?? 0) + 1;
      if (t.completedAt == null) {
        incomplete.add(t.listId);
      }
    }
    final next = {
      for (final l in lists)
        l.id: l.id != TodoService.defaultListId &&
            l.archivedAt == null &&
            (counts[l.id] ?? 0) > 0 &&
            !incomplete.contains(l.id)
    };
    if (mounted && !mapEquals(next, _archivable)) {
      setState(() => _archivable = next);
    }
  }

  Future<void> _onListsChanged(List<TaskListRow> lists) async {
    _lists = lists;
    final titles = {for (final l in lists) l.id: l.title};
    if (mounted && !mapEquals(titles, _listTitles)) {
      setState(() => _listTitles = titles);
    }
    final archivedCount = lists.where((l) => l.archivedAt != null).length;
    if (mounted && archivedCount != _archivedCount) {
      setState(() => _archivedCount = archivedCount);
    }
    _recomputeArchivable(lists);
    if (_listMissingCheckPending ||
        _view != 'list' ||
        lists.any((l) => l.id == _listId)) {
      return;
    }
    _listMissingCheckPending = true;
    final id = _listId!;
    final row = await service.watchList(id).first;
    _listMissingCheckPending = false;
    if (!mounted || _view != 'list' || _listId != id) {
      return;
    }
    if (row != null && !row.deleted) {
      return;
    }
    logInfo('skip, 当前清单已删回落我的一天, listId: $id');
    setState(() {
      _view = 'myDay';
      _listId = null;
    });
    await widget.appState.resetOpenLocation();
  }

  void _syncListener() {
    final c = widget.controller;
    if (c.syncing) {
      return;
    }
    if (c.lastError != null && c.lastError != _seenError) {
      if (c.lastTrigger == '手动' || c.lastTrigger == '下拉') {
        _seenError = c.lastError;
        _syncSnack('同步失败：${c.lastError}');
      } else {
        logInfo(
            'skip, 自动同步失败不弹提示仅记日志, trigger: ${c.lastTrigger}, err: ${c.lastError}');
      }
    } else if (c.lastReport != null &&
        c.lastSyncAt != _seenSyncAt &&
        c.lastReport!.pushed + c.lastReport!.pulled > 0) {
      _seenSyncAt = c.lastSyncAt;
      if (c.lastTrigger == '手动' || c.lastTrigger == '下拉') {
        _syncSnack('同步完成 ↑${c.lastReport!.pushed} ↓${c.lastReport!.pulled}');
      } else {
        logInfo(
            'skip, 自动同步成功不弹提示仅记日志, trigger: ${c.lastTrigger}, pushed: ${c.lastReport!.pushed}, pulled: ${c.lastReport!.pulled}');
      }
    }
  }

  void _syncSnack(String msg) {
    if (!mounted) {
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    final left = width - TLayout.syncToastWidth - TSpacing.lg;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.only(
          left: left > TSpacing.lg ? left : TSpacing.lg,
          right: TSpacing.lg,
          bottom: TSpacing.lg),
    ));
  }

  void _snack(String msg) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  void _enterSearch() {
    if (!_searchActive) {
      logInfo('done, 进入全局搜索, from: $_view:${_listId ?? '-'}');
      setState(() => _searchActive = true);
    }
    _searchFocus.requestFocus();
  }

  void _exitSearch() {
    if (!_searchActive) {
      return;
    }
    logInfo('done, 退出全局搜索, query: ${_searchController.text}');
    setState(() {
      _searchActive = false;
      _searchController.clear();
    });
    _homeFocus.requestFocus();
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SettingsPage(
            controller: widget.controller, appState: widget.appState)));
  }

  void _openDetail(String taskId,
      {bool focusTitle = false, bool collapseStack = false}) {
    _activeDetailTaskId = taskId;
    final route = MaterialPageRoute(
        builder: (_) => TaskDetailPage(
            service: service,
            controller: widget.controller,
            taskId: taskId,
            focusTitleOnOpen: focusTitle,
            appState: widget.appState));
    final navigator = Navigator.of(context);
    final popped = collapseStack
        ? navigator.pushAndRemoveUntil(route, (r) => r.isFirst)
        : navigator.push(route);
    popped.then((_) {
      if (_activeDetailTaskId == taskId) {
        _activeDetailTaskId = null;
      }
    });
  }

  static bool _isImageFileName(String name) {
    const imageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) {
      return false;
    }
    return imageExtensions.contains(name.substring(dot + 1).toLowerCase());
  }

  Future<void> _onFilesDropped(List<DroppedFile> files) async {
    final accepted = <DroppedFile>[];
    for (final f in files) {
      if (f.size > TodoService.maxAttachmentBytes) {
        logInfo('skip, 拖入文件超过单文件上限, '
            'name: ${f.name}, size: ${f.size}, '
            'max: ${TodoService.maxAttachmentBytes}');
        continue;
      }
      accepted.add(f);
    }
    if (!mounted) {
      return;
    }
    if (accepted.isEmpty) {
      _snack('文件超过 25MB 上限');
      return;
    }
    if (accepted.length < files.length) {
      _snack('部分文件超过 25MB 上限，已跳过');
    }
    final picked = <PickedAttachment>[];
    for (final f in accepted) {
      try {
        picked.add(PickedAttachment(name: f.name, bytes: await f.read()));
      } catch (err) {
        logError('fail, 读取拖入文件失败, name: ${f.name}, err: $err');
        _snack('读取文件失败：${f.name}');
      }
    }
    if (!mounted || picked.isEmpty) {
      return;
    }
    final detailTaskId = _activeDetailTaskId;
    if (detailTaskId != null) {
      for (final p in picked) {
        await _attachToTask(detailTaskId, p);
      }
      _snack('已附加 ${picked.length} 个附件');
      return;
    }
    if (_stagedImages.isNotEmpty) {
      await _commitStaged();
    }
    final view = _view;
    final listId = _listId;
    final taskId = await service.addTask(
      listId: view == 'list' ? listId! : TodoService.defaultListId,
      title: picked.every((p) => _isImageFileName(p.name)) ? '图片' : '文件',
      important: view == 'important',
      myDay: view == 'myDay',
      dueAt: view == 'planned' ? service.todayMs : null,
    );
    for (final p in picked) {
      await _attachToTask(taskId, p);
    }
    if (!mounted) {
      return;
    }
    _openDetail(taskId, focusTitle: true);
  }

  Future<void> _attachToTask(String taskId, PickedAttachment p) async {
    try {
      await service.addAttachment(
          taskId: taskId, name: p.name, bytes: p.bytes);
    } catch (err) {
      logError('fail, 拖入文件添加附件失败, '
          'task: $taskId, name: ${p.name}, err: $err');
      _snack('添加附件失败');
    }
  }

  Future<void> _onSharedImages(List<PickedAttachment> images) async {
    final accepted = <PickedAttachment>[];
    for (final img in images) {
      if (img.bytes.length > TodoService.maxAttachmentBytes) {
        logInfo('skip, 分享图片超过单文件上限, '
            'name: ${img.name}, size: ${img.bytes.length}, '
            'max: ${TodoService.maxAttachmentBytes}');
        continue;
      }
      accepted.add(img);
    }
    if (!mounted) {
      return;
    }
    if (accepted.isEmpty) {
      _snack('图片超过 25MB 上限');
      return;
    }
    if (accepted.length < images.length) {
      _snack('部分图片超过 25MB 上限，已跳过');
    }
    if (_stagedImages.isNotEmpty) {
      await _commitStaged();
    }
    final view = _view;
    final listId = _listId;
    final taskId = await service.addTask(
      listId: view == 'list' ? listId! : TodoService.defaultListId,
      title: '图片',
      important: view == 'important',
      myDay: view == 'myDay',
      dueAt: view == 'planned' ? service.todayMs : null,
    );
    for (final img in accepted) {
      try {
        await service.addAttachment(
            taskId: taskId, name: img.name, bytes: img.bytes);
      } catch (err) {
        logError('fail, 分享图片添加附件失败, '
            'task: $taskId, name: ${img.name}, err: $err');
        _snack('添加附件失败');
      }
    }
    if (!mounted) {
      return;
    }
    _openDetail(taskId, focusTitle: true, collapseStack: true);
  }

  Future<void> _addTask() async {
    if (_stagedImages.isNotEmpty) {
      await _commitStaged();
      _addFocus.requestFocus();
      return;
    }
    final title = _addController.text.trim();
    if (title.isEmpty) {
      return;
    }
    final listId = _view == 'list' ? _listId! : TodoService.defaultListId;
    await service.addTask(
      listId: listId,
      title: title,
      important: _view == 'important',
      myDay: _view == 'myDay',
      dueAt: _view == 'planned' ? service.todayMs : null,
    );
    _addController.clear();
    _addFocus.requestFocus();
  }

  void _onAddFocusChanged() {
    if (_pickingImages) {
      return;
    }
    if (!_addFocus.hasFocus && _stagedImages.isNotEmpty) {
      _commitStaged();
    }
  }

  void _stageImage(Uint8List bytes) {
    if (bytes.length > TodoService.maxAttachmentBytes) {
      logInfo('skip, 粘贴图片超过单文件上限, '
          'size: ${bytes.length}, max: ${TodoService.maxAttachmentBytes}');
      _snack('图片超过 25MB 上限');
      return;
    }
    setState(() {
      if (_stagedImages.isEmpty) {
        _stagedView = _view;
        _stagedListId = _listId;
      }
      _stagedImages
          .add(PickedAttachment(name: pastedImageName(), bytes: bytes));
    });
  }

  void _stagePickedImage(PickedAttachment img) {
    if (img.bytes.length > TodoService.maxAttachmentBytes) {
      logInfo('skip, 选择附件超过单文件上限, '
          'name: ${img.name}, size: ${img.bytes.length}, '
          'max: ${TodoService.maxAttachmentBytes}');
      _snack(_isImageFileName(img.name)
          ? '图片超过 25MB 上限'
          : '文件超过 25MB 上限');
      return;
    }
    setState(() {
      if (_stagedImages.isEmpty) {
        _stagedView = _view;
        _stagedListId = _listId;
      }
      _stagedImages.add(img);
    });
  }

  Future<void> _pickForAdd() async {
    if (_pickingImages) {
      return;
    }
    _pickingImages = true;
    final album = _useAlbumImagePicker;
    try {
      final picked = await (album
          ? (widget.pickImages ?? pickImages)
          : (widget.pickFiles ?? pickAttachments))();
      if (!mounted || picked.isEmpty) {
        return;
      }
      for (final img in picked) {
        _stagePickedImage(img);
      }
      _addFocus.requestFocus();
    } catch (err) {
      logError('fail, 打开${album ? '图片' : '文件'}选择器失败, err: $err');
      _snack(album ? '选择图片失败' : '选择文件失败');
    } finally {
      _pickingImages = false;
    }
  }

  void _removeStagedImage(int index) {
    setState(() {
      _stagedImages.removeAt(index);
      if (_stagedImages.isEmpty) {
        _stagedView = null;
        _stagedListId = null;
      }
    });
  }

  Future<void> _commitStaged() async {
    if (_stagedImages.isEmpty) {
      return;
    }
    final images = List<PickedAttachment>.of(_stagedImages);
    final allImages = images.every((p) => _isImageFileName(p.name));
    final view = _stagedView!;
    final listId = _stagedListId;
    final title = _addController.text.trim();
    if (!mounted) {
      logInfo('skip, 页面已关闭暂存附件未提交, count: ${images.length}');
      _stagedImages.clear();
      _stagedView = null;
      _stagedListId = null;
      return;
    }
    _stagedImages.clear();
    _stagedView = null;
    _stagedListId = null;
    _addController.clear();
    setState(() {});
    final taskId = await service.addTask(
      listId: view == 'list' ? listId! : TodoService.defaultListId,
      title: title.isEmpty ? (allImages ? '图片' : '文件') : title,
      important: view == 'important',
      myDay: view == 'myDay',
      dueAt: view == 'planned' ? service.todayMs : null,
    );
    for (final img in images) {
      try {
        await service.addAttachment(
            taskId: taskId, name: img.name, bytes: img.bytes);
      } catch (err) {
        logError('fail, 暂存附件添加附件失败, '
            'task: $taskId, name: ${img.name}, err: $err');
        _snack('添加附件失败');
      }
    }
    if (!mounted) {
      return;
    }
    _snack(allImages ? '已创建任务并附加图片' : '已创建任务并附加附件');
  }

  Widget _stagedThumb(int index) {
    final scheme = Theme.of(context).colorScheme;
    final staged = _stagedImages[index];
    if (!_isImageFileName(staged.name)) {
      return Container(
        key: ValueKey('staged-image-$index'),
        height: 48,
        padding: const EdgeInsets.only(
            left: TSpacing.sm, right: TSpacing.xs),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(TRadius.sm),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.insert_drive_file_outlined,
              size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: TSpacing.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(staged.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            child: IconButton(
              tooltip: '',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 24, minHeight: 24),
              iconSize: 14,
              onPressed: () => _removeStagedImage(index),
              icon: const Icon(Icons.close),
            ),
          ),
        ]),
      );
    }
    return SizedBox(
      key: ValueKey('staged-image-$index'),
      width: 48,
      height: 48,
      child: Stack(children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TRadius.sm),
            child: Image.memory(
              _stagedImages[index].bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(
                color: scheme.surfaceContainerHighest,
                child: Icon(Icons.broken_image_outlined,
                    size: 20, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
        Positioned(
          top: 2,
          right: 2,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            child: Material(
              color: scheme.surfaceContainerHighest,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: '',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 24, minHeight: 24),
                iconSize: 14,
                onPressed: () => _removeStagedImage(index),
                icon: const Icon(Icons.close),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Future<String?> _textDialog(String title,
      {String initial = '', String action = '确定'}) async {
    final c = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: c,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: Text(action)),
        ],
      ),
    );
    c.dispose();
    return result;
  }

  Future<bool> _confirm(String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _listMenu(TaskListRow list, Offset pos) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'rename', child: Text('重命名')),
        if (_archivable[list.id] ?? false)
          const PopupMenuItem(value: 'archive', child: Text('归档')),
        if (list.id != TodoService.defaultListId)
          const PopupMenuItem(value: 'delete', child: Text('删除')),
      ],
    );
    if (!mounted || action == null) {
      return;
    }
    if (action == 'rename') {
      final title =
          await _textDialog('重命名清单', initial: list.title, action: '保存');
      if (title != null && title.trim().isNotEmpty) {
        await service.renameList(list, title.trim());
      }
    } else if (action == 'archive') {
      try {
        await service.archiveList(list);
      } catch (err) {
        logError('fail, 归档清单失败, list: ${list.id}, err: $err');
        _snack('归档失败：清单需至少 1 个任务且全部完成');
        return;
      }
      _snack('已归档，可在侧栏底部「已归档」查看');
      if (_view == 'list' && _listId == list.id) {
        setState(() {
          _view = 'myDay';
          _listId = null;
        });
        await widget.appState.resetOpenLocation();
      }
    } else if (action == 'delete') {
      if (await _confirm('删除清单「${list.title}」及其全部任务？')) {
        await service.deleteList(list);
        if (_listId == list.id) {
          setState(() {
            _view = 'myDay';
            _listId = null;
          });
          await widget.appState.resetOpenLocation();
        }
      }
    }
  }

  Future<void> _newList() async {
    final title = await _textDialog('新建清单', action: '创建');
    if (title != null && title.trim().isNotEmpty) {
      final id = await service.addList(title.trim());
      setState(() {
        _view = 'list';
        _listId = id;
      });
      await widget.appState.setOpenLocation('list', id);
    }
  }

  Widget _navTile(
      {Key? key,
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      void Function(Offset)? onMenu,
      void Function(bool)? onHover,
      Widget? trailing}) {
    final scheme = Theme.of(context).colorScheme;
    final tile = Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: TSpacing.sm, vertical: TSpacing.xs / 2),
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: 0.18)
            : widget.appState.sidebarOpaque
                ? scheme.surfaceContainerLow
                : Colors.transparent,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: BorderRadius.circular(TRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: TSpacing.lg, vertical: TSpacing.md),
            child: Row(children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: onMenu == null
                      ? null
                      : (d) => onMenu(d.globalPosition),
                  child: Row(children: [
                    Icon(icon,
                        size: 20,
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant),
                    const SizedBox(width: TSpacing.md),
                    Expanded(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: selected ? scheme.primary : null,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400))),
                  ]),
                ),
              ),
              ?trailing,
            ]),
          ),
        ),
      ),
    );
    Widget result = tile;
    if (onMenu != null) {
      result = GestureDetector(
        onSecondaryTapDown: (d) => onMenu(d.globalPosition),
        child: result,
      );
    }
    if (onHover != null) {
      result = MouseRegion(
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: result,
      );
    }
    if (key != null) {
      result = KeyedSubtree(key: key, child: result);
    }
    return result;
  }

  Widget _listNavTile(TaskListRow l, int index) {
    final scheme = Theme.of(context).colorScheme;
    final mobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final handleVisible = mobile || _hoverListId == l.id;
    return _navTile(
      key: ValueKey('list-${l.id}'),
      icon: Icons.format_list_bulleted,
      label: l.title,
      selected: _view == 'list' && _listId == l.id,
      onTap: () {
        setState(() {
          _view = 'list';
          _listId = l.id;
        });
        widget.appState.setOpenLocation('list', l.id);
      },
      onMenu: (pos) => _listMenu(l, pos),
      onHover: (entered) {
        if (entered) {
          if (_hoverListId != l.id) {
            setState(() => _hoverListId = l.id);
          }
        } else if (_hoverListId == l.id) {
          setState(() => _hoverListId = null);
        }
      },
      trailing: IgnorePointer(
        ignoring: !handleVisible,
        child: Opacity(
          opacity: handleVisible ? 1 : 0,
          child: ReorderableDragStartListener(
            index: index,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(TSpacing.xs),
                child: Icon(Icons.drag_handle,
                    size: 18, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openArchived() {
    Navigator.of(context).push(MaterialPageRoute<String>(
        builder: (_) => ArchivedListsPage(
            service: service,
            retentionDays: widget.controller.retentionDays)))
        .then((listId) {
      if (!mounted || listId == null) {
        return;
      }
      setState(() {
        _view = 'list';
        _listId = listId;
      });
      widget.appState.setOpenLocation('list', listId);
    });
  }

  Widget _sidebar() {
    final scheme = Theme.of(context).colorScheme;
    return StreamBuilder<List<TaskListRow>>(
      stream: service.watchActiveLists(),
      builder: (context, snap) {
        final lists = snap.data ?? const [];
        return ColoredBox(
          color: widget.appState.sidebarOpaque
              ? scheme.surface
              : Colors.transparent,
          child: Column(children: [
            Expanded(
                child: ListView(
            padding: const EdgeInsets.symmetric(vertical: TSpacing.sm),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(
                    TSpacing.lg, TSpacing.sm, TSpacing.lg, TSpacing.md),
                child: Row(children: [
                  BrandMark(size: 28),
                  SizedBox(width: TSpacing.md),
                  Text('Todo',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ]),
              ),
              for (final (key, label, icon) in _smartViews)
              _navTile(
                icon: icon,
                label: label,
                selected: _view == key,
                onTap: () {
                  setState(() {
                    _view = key;
                    _listId = null;
                  });
                  widget.appState.setOpenLocation(key, null);
                },
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(
                  TSpacing.lg, TSpacing.lg, TSpacing.lg, TSpacing.xs),
              child: Text('清单', style: TextStyle(fontSize: 12)),
            ),
            if (lists.isNotEmpty)
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: (oldIndex, newIndex) {
                  final moved = lists[oldIndex];
                  final rest = [...lists]..removeAt(oldIndex);
                  final prev = newIndex > 0 ? rest[newIndex - 1] : null;
                  final next =
                      newIndex < rest.length ? rest[newIndex] : null;
                  service.moveList(moved, prev, next);
                },
                children: [
                  for (var i = 0; i < lists.length; i++)
                    _listNavTile(lists[i], i),
                ],
              ),
            _navTile(
                icon: Icons.add,
                label: '新建清单',
                selected: false,
                onTap: _newList),
            if (_archivedCount > 0)
              _navTile(
                  icon: Icons.archive_outlined,
                  label: '已归档',
                  selected: false,
                  onTap: _openArchived),
            ],
          )),
            Padding(
              padding: const EdgeInsets.all(TSpacing.sm),
              child: Row(children: [
                IconButton(
                  tooltip: '',
                  onPressed: widget.controller.syncing ||
                          !widget.controller.configured
                      ? null
                      : () => widget.controller.syncNow(trigger: '手动'),
                  icon: widget.controller.syncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync),
                ),
                IconButton(
                  tooltip: '',
                  onPressed: _openSettings,
                  icon: const Icon(Icons.settings_outlined),
                ),
              ]),
            ),
          ]),
        );
      },
    );
  }

  Widget _chip(IconData icon, String label) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: TSpacing.sm, vertical: TSpacing.xs / 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(TRadius.sm),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: TSpacing.xs),
        Text(label,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ]),
    );
  }

  double _taskTitleSize(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!.fontSize! *
      widget.appState.effectiveTaskFontScale /
      widget.appState.fontScale;

  Widget _taskCard(TaskRow t,
      {int? reorderIndex,
      bool delayedDrag = false,
      String? listLabel}) {
    final scheme = Theme.of(context).colorScheme;
    final completed = t.completedAt != null;
    final images = _taskImages[t.id] ?? const <AttachmentRow>[];
    final showChips = !completed &&
        (t.dueAt != null ||
            t.remindAt != null ||
            t.repeatRule != null ||
            t.myDayOn == service.todayMs ||
            listLabel != null);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final row = Material(
      key: ValueKey('task-${t.id}'),
      type: MaterialType.transparency,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        onTap: () => _openDetail(t.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TSpacing.lg),
          child: Container(
            decoration: BoxDecoration(
              border:
                  Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            padding: const EdgeInsets.symmetric(vertical: TSpacing.md),
            child: Row(children: [
              IconButton(
                tooltip: '',
                visualDensity: VisualDensity.compact,
                onPressed: () => service.toggleComplete(t),
                icon: Icon(
                    completed ? Icons.check_circle : Icons.circle_outlined,
                    color:
                        completed ? scheme.primary : scheme.onSurfaceVariant),
              ),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.title,
                          maxLines: widget.appState.taskTitleLines,
                          overflow: TextOverflow.ellipsis,
                          style: completed
                              ? TextStyle(
                                  decoration: TextDecoration.lineThrough,
                                  color: scheme.onSurfaceVariant,
                                  fontSize: _taskTitleSize(context))
                              : TextStyle(
                                  color: dark ? TColors.inkStrongDark : null,
                                  fontSize: _taskTitleSize(context))),
                      if (showChips)
                        Padding(
                          padding: const EdgeInsets.only(top: TSpacing.xs),
                          child: Wrap(
                              spacing: TSpacing.sm,
                              runSpacing: TSpacing.xs,
                              children: [
                                if (listLabel != null)
                                  _chip(Icons.format_list_bulleted, listLabel),
                                if (t.dueAt != null)
                                  _chip(Icons.event_outlined, fmtDay(t.dueAt!)),
                                if (t.remindAt != null)
                                  _chip(Icons.notifications_outlined,
                                      fmtDateTime(t.remindAt!)),
                                if (t.repeatRule != null)
                                  _chip(Icons.repeat, '重复'),
                                if (t.myDayOn == service.todayMs)
                                  _chip(Icons.wb_sunny_outlined, '我的一天'),
                              ]),
                        ),
                    ]),
              ),
              if (images.isNotEmpty)
                _TaskThumb(
                  key: ValueKey('task-thumb-${t.id}'),
                  attachment: images.first,
                  count: images.length,
                  canLoad: _cachedHashes.contains(images.first.blobHash) ||
                      widget.controller.configured,
                  loadBytes: () =>
                      widget.controller.ensureBlob(images.first.blobHash),
                  onTap: () => _openTaskImages(t),
                  onMenu: (pos) => _thumbMenu(t, pos),
                ),
              IconButton(
                tooltip: '',
                visualDensity: VisualDensity.compact,
                onPressed: () => service.toggleImportant(t),
                icon: Icon(t.important ? Icons.star : Icons.star_border,
                    color:
                        t.important ? scheme.primary : scheme.onSurfaceVariant),
              ),
              if (reorderIndex != null && !delayedDrag)
                ReorderableDragStartListener(
                  index: reorderIndex,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.all(TSpacing.sm),
                      child: Icon(Icons.drag_handle,
                          size: 18, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
    if (reorderIndex != null && delayedDrag) {
      return ReorderableDelayedDragStartListener(
          key: ValueKey('task-${t.id}'), index: reorderIndex, child: row);
    }
    return row;
  }

  bool get _useNativeImagePreview =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  void _prefetchTaskThumbs(List<TaskRow> tasks) {
    if (!widget.controller.configured) {
      return;
    }
    for (final t in tasks) {
      final images = _taskImages[t.id];
      if (images == null || images.isEmpty) {
        continue;
      }
      final hash = images.first.blobHash;
      if (_cachedHashes.contains(hash) || !_thumbTried.add(hash)) {
        continue;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) {
          return;
        }
        try {
          await widget.controller.ensureBlob(hash);
        } catch (err) {
          logError('fail, 任务卡缩略图下载失败, task: ${t.id}, hash: $hash, err: $err');
        }
      });
    }
  }

  Future<void> _openTaskImages(TaskRow t) async {
    final images = _taskImages[t.id] ?? const <AttachmentRow>[];
    if (images.isEmpty) {
      return;
    }
    final Uint8List bytes;
    try {
      bytes = await widget.controller.ensureBlob(images.first.blobHash);
    } catch (err) {
      logError('fail, 打开任务图片失败, task: ${t.id}, err: $err');
      _snack(widget.controller.configured
          ? '附件下载失败'
          : '未配置同步，无法下载该附件');
      return;
    }
    if (!mounted) {
      return;
    }
    if (widget.openImagePreview != null) {
      widget.openImagePreview!();
      return;
    }
    if (kIsWeb || _useNativeImagePreview) {
      try {
        await imagePreview.open(images, 0, bytes,
            MediaQuery.of(context).size,
            loadBytes: (row) => widget.controller.ensureBlob(row.blobHash));
      } catch (err) {
        logError('fail, 打开图片预览窗失败, task: ${t.id}, err: $err');
        _snack('打开图片失败');
      }
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ImageGalleryPage(
        images: images,
        initialIndex: 0,
        loadBytes: (row) => widget.controller.ensureBlob(row.blobHash),
        quickSave: widget.quickSave,
        copyImage: widget.copyImage,
        saveFileAs: widget.saveFileAs,
        deleteImage: widget.service.deleteAttachment,
        readSavedDir: () => widget.controller.store.meta('saveDir'),
        writeSavedDir: (dir) =>
            widget.controller.store.setMeta('saveDir', dir),
      ),
    ));
  }

  Future<Uint8List?> _thumbActionBytes(AttachmentRow a) async {
    try {
      return await widget.controller.ensureBlob(a.blobHash);
    } catch (err) {
      logError('fail, 缩略图菜单取图片字节失败, name: ${a.name}, err: $err');
      _snack('图片下载失败');
      return null;
    }
  }

  Future<void> _thumbMenu(TaskRow t, Offset pos) async {
    final images = _taskImages[t.id] ?? const <AttachmentRow>[];
    if (_thumbMenuActing || images.isEmpty) {
      return;
    }
    final a = images.first;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: imageMenuItems(context, showSaveAll: images.length > 1),
    );
    if (!mounted || action == null) {
      return;
    }
    _thumbMenuActing = true;
    try {
      switch (action) {
        case 'copy':
          await _thumbCopy(a);
        case 'quickSave':
          await _thumbQuickSave(a);
        case 'quickSaveAll':
          await _thumbQuickSaveAll(images);
        case 'save':
          await _thumbSaveAs(a);
        case 'delete':
          await _thumbDelete(a);
      }
    } finally {
      _thumbMenuActing = false;
    }
  }

  Future<void> _thumbCopy(AttachmentRow a) async {
    final bytes = await _thumbActionBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      await (widget.copyImage ?? writeClipboardImage)(bytes);
      _snack('图片已复制');
    } catch (err) {
      logError('fail, 缩略图复制失败, name: ${a.name}, size: ${bytes.length}, err: $err');
      _snack('图片复制失败');
    }
  }

  Future<void> _thumbQuickSave(AttachmentRow a) async {
    final bytes = await _thumbActionBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      final savedDir = await widget.controller.store.meta('saveDir');
      final saved = await (widget.quickSave ?? quickSaveImage)(bytes, a.name,
          savedDir: savedDir);
      if (!mounted) {
        return;
      }
      if (saved) {
        _snack('已保存');
        return;
      }
    } catch (err) {
      logError('fail, 缩略图快速保存失败转另存为, name: ${a.name}, err: $err');
      if (!mounted) {
        return;
      }
    }
    await _thumbSaveAs(a, bytes: bytes);
  }

  Future<void> _thumbSaveAs(AttachmentRow a, {Uint8List? bytes}) async {
    final data = bytes ?? await _thumbActionBytes(a);
    if (data == null || !mounted) {
      return;
    }
    try {
      final path = await (widget.saveFileAs ?? saveAttachmentAs)(data, a.name);
      if (path == null) {
        return;
      }
      final dir = saveDirOfPath(path);
      if (dir != null) {
        await widget.controller.store.setMeta('saveDir', dir);
      }
      _snack('已保存');
    } catch (err) {
      logError('fail, 缩略图另存为失败, name: ${a.name}, err: $err');
      _snack('保存失败');
    }
  }

  Future<void> _thumbQuickSaveAll(List<AttachmentRow> images) async {
    final all = List.of(images);
    final savedDir = await widget.controller.store.meta('saveDir');
    var ok = 0;
    final failNames = <String>[];
    for (final a in all) {
      Uint8List? bytes;
      try {
        bytes = await widget.controller.ensureBlob(a.blobHash);
      } catch (err) {
        logError('fail, 缩略图保存全部取字节失败, name: ${a.name}, err: $err');
      }
      var saved = false;
      if (bytes != null && mounted) {
        try {
          saved = await (widget.quickSave ?? quickSaveImage)(bytes, a.name,
              savedDir: savedDir);
        } catch (err) {
          logError('fail, 缩略图保存全部单张失败, name: ${a.name}, err: $err');
        }
      }
      if (saved) {
        ok++;
      } else {
        failNames.add(a.name);
      }
      if (!mounted) {
        return;
      }
    }
    if (failNames.isEmpty) {
      _snack('已保存 $ok 张图片');
      return;
    }
    logInfo('skip, 缩略图保存全部部分失败, total: ${all.length}, '
        'ok: $ok, failNameL: $failNames');
    _snack('已保存 $ok 张，失败 ${failNames.length} 张');
  }

  Future<void> _thumbDelete(AttachmentRow a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('删除附件「${a.name}」？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (!(ok ?? false) || !mounted) {
      return;
    }
    await widget.service.deleteAttachment(a);
  }

  static final ScrollBehavior _refreshScrollBehavior =
      const MaterialScrollBehavior().copyWith(dragDevices: {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.unknown,
  });

  Widget _refreshSync(Widget child) {
    return ScrollConfiguration(
      behavior: _refreshScrollBehavior,
      child: RefreshIndicator(
        onRefresh: () => widget.controller.syncNow(trigger: '下拉'),
        child: child,
      ),
    );
  }

  Widget _taskPane() {
    final searching = _searchActive;
    final sort = widget.appState.taskSort;
    final reorderable = !searching &&
        sort == AppState.taskSortManual &&
        (_view == 'list' || _view == 'myDay');
    final mobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return StreamBuilder<List<TaskRow>>(
      stream: searching
          ? service.watchTasks('all')
          : service.watchTasks(_view,
              listId: _listId,
              createdAsc: sort == AppState.taskSortManual
                  ? null
                  : sort == AppState.taskSortCreatedAsc),
      builder: (context, snap) {
        final tasks = snap.data ?? const [];
        final visible = searching
            ? TodoService.searchTasks(
                tasks, _allSteps, _searchController.text)
            : tasks;
        final active = searching
            ? visible
            : visible.where((t) => t.completedAt == null).toList();
        final completed = searching
            ? const <TaskRow>[]
            : visible.where((t) => t.completedAt != null).toList();
        _prefetchTaskThumbs(
            [...active, if (_showCompleted) ...completed]);
        final scheme = Theme.of(context).colorScheme;
        return ColoredBox(
          color: widget.appState.paneOpaque(tasks.isNotEmpty)
              ? scheme.surface
              : Colors.transparent,
          child: Column(children: [
          if (!searching)
            Padding(
            padding: const EdgeInsets.fromLTRB(
                TSpacing.lg, TSpacing.lg, TSpacing.lg, TSpacing.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_stagedImages.isNotEmpty)
                  TapRegion(
                    groupId: EditableText,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: TSpacing.sm),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: TSpacing.sm,
                            runSpacing: TSpacing.xs,
                            children: [
                              for (var i = 0; i < _stagedImages.length; i++)
                                _stagedThumb(i),
                            ],
                          ),
                          const SizedBox(height: TSpacing.xs),
                          Text('回车创建，离开自动创建',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                ImagePasteScope(
                  isLive: () => mounted && _addFocus.hasFocus,
                  onImage: _stageImage,
                  readImage: widget.readClipboardImage,
                  child: TextField(
                    controller: _addController,
                    focusNode: _addFocus,
                    maxLines: null,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: _stagedImages.isEmpty
                          ? '添加任务'
                          : '输入任务名称，回车或直接离开创建',
                      prefixIcon: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        child: IconButton(
                            tooltip: '',
                            onPressed: _pickForAdd,
                            icon: const Icon(Icons.add)),
                      ),
                      suffixIcon: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        child: IconButton(
                            tooltip: '',
                            onPressed: _addTask,
                            icon: const Icon(Icons.arrow_upward)),
                      ),
                    ),
                    onSubmitted: (_) => _addTask(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _refreshSync(ListView(
              padding: const EdgeInsets.only(bottom: TSpacing.lg),
              children: [
                if (active.isEmpty && completed.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(TSpacing.xxl),
                    child: Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                            searching
                                ? Icons.search_off
                                : Icons.check_circle_outline,
                            size: 40, color: scheme.onSurfaceVariant),
                        const SizedBox(height: TSpacing.md),
                        Text(searching ? '未找到匹配任务' : '暂无任务',
                            style:
                                TextStyle(color: scheme.onSurfaceVariant)),
                        const SizedBox(height: TSpacing.xs),
                        Text(
                            searching
                                ? '换个关键词试试'
                                : '在上方输入框添加第一条任务',
                            style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                if (reorderable)
                  ReorderableListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    onReorderItem: (oldIndex, newIndex) {
                      final moved = active[oldIndex];
                      final rest = [...active]..removeAt(oldIndex);
                      final prev = newIndex > 0 ? rest[newIndex - 1] : null;
                      final next =
                          newIndex < rest.length ? rest[newIndex] : null;
                      service.moveTask(moved, prev, next);
                    },
                    children: [
                      for (var i = 0; i < active.length; i++)
                        _taskCard(active[i],
                            reorderIndex: i, delayedDrag: mobile),
                    ],
                  )
                else
                  for (var i = 0; i < active.length; i++)
                    _taskCard(active[i],
                        listLabel: searching ? _listTitles[active[i].listId] : null),
                if (completed.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: TSpacing.lg, vertical: TSpacing.sm),
                    child: InkWell(
                      mouseCursor: WidgetStateMouseCursor.clickable,
                      borderRadius: BorderRadius.circular(TRadius.sm),
                      onTap: () =>
                          setState(() => _showCompleted = !_showCompleted),
                      child: Padding(
                        padding: const EdgeInsets.all(TSpacing.sm),
                        child: Row(children: [
                          Icon(
                              _showCompleted
                                  ? Icons.expand_more
                                  : Icons.chevron_right,
                              size: 18),
                          const SizedBox(width: TSpacing.xs),
                          Text('已完成 (${completed.length})'),
                        ]),
                      ),
                    ),
                  ),
                if (_showCompleted)
                  for (var i = 0; i < completed.length; i++)
                    _taskCard(completed[i]),
              ],
            )),
          ),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return FileDrop(onFiles: _onFilesDropped, child: _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    final bindings = <ShortcutActivator, VoidCallback>{};
    bindings[LogicalKeySet(LogicalKeyboardKey.escape)] = _exitSearch;
    if (!kIsWeb) {
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.meta
          : LogicalKeyboardKey.control;
      bindings[LogicalKeySet(modifier, LogicalKeyboardKey.comma)] =
          _openSettings;
      final desktop = defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux;
      if (desktop) {
        bindings[SingleActivator(LogicalKeyboardKey.keyF,
            meta: modifier == LogicalKeyboardKey.meta,
            control: modifier == LogicalKeyboardKey.control,
            includeRepeats: false)] = _enterSearch;
      }
    }
    final smartLabel = _smartViews
        .firstWhere((v) => v.$1 == _view, orElse: () => _smartViews.first)
        .$2;
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        focusNode: _homeFocus,
        autofocus: true,
        child: ListenableBuilder(
        listenable: Listenable.merge([widget.controller, widget.appState]),
        builder: (context, _) {
          final appState = widget.appState;
          return LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth >= TLayout.wideBreakpoint;
            final scaffold = Scaffold(
              backgroundColor:
                  appState.bgActive ? Colors.transparent : null,
              appBar: AppBar(
                actionsPadding: const EdgeInsets.only(right: TSpacing.sm),
                titleSpacing: _searchActive && wide ? 0 : null,
                title: _searchActive
                    ? Padding(
                        padding: EdgeInsets.only(
                            left: wide ? TLayout.sidebarWidth + 1 : 0),
                        child: TextField(
                          controller: _searchController,
                          focusNode: _searchFocus,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: '搜索任务、步骤、备注',
                            border: InputBorder.none,
                            contentPadding:
                                wide ? EdgeInsets.zero : null,
                            suffixIcon: Focus(
                              canRequestFocus: false,
                              skipTraversal: true,
                              child: IconButton(
                                  tooltip: '',
                                  onPressed: _exitSearch,
                                  icon: const Icon(Icons.close)),
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      )
                    : _view == 'list'
                        ? StreamBuilder<TaskListRow?>(
                            stream: service.watchList(_listId!),
                            builder: (context, snap) =>
                                Text(snap.data?.title ?? '清单'))
                        : Text(smartLabel),
                actions: [
                  if (!_searchActive)
                    Semantics(
                      button: true,
                      label: '排序',
                      child: IconButton(
                          tooltip: '',
                          onPressed: widget.appState.cycleTaskSort,
                          icon: Icon(switch (widget.appState.taskSort) {
                            AppState.taskSortCreatedAsc => Icons.arrow_upward,
                            AppState.taskSortCreatedDesc =>
                              Icons.arrow_downward,
                            _ => Icons.sort,
                          })),
                    ),
                  if (!_searchActive)
                    Semantics(
                      button: true,
                      label: '搜索',
                      child: IconButton(
                          tooltip: '',
                          onPressed: _enterSearch,
                          icon: const Icon(Icons.search)),
                    ),
                ],
              ),
              drawer: wide
                  ? null
                  : Drawer(child: SafeArea(child: _sidebar())),
              body: SafeArea(
                child: wide
                    ? Row(children: [
                        SizedBox(
                            width: TLayout.sidebarWidth, child: _sidebar()),
                        Container(
                            width: 1,
                            color: Theme.of(context)
                                .colorScheme
                                .outlineVariant),
                        Expanded(child: _taskPane()),
                      ])
                    : _taskPane(),
              ),
            );
            return appState.bgActive
                ? Stack(fit: StackFit.expand, children: [
                    Positioned.fill(
                      child: ShellBackground(
                          theme: appState.theme, enabled: appState.shapes),
                    ),
                    scaffold,
                  ])
                : scaffold;
          });
        },
      ),
      ),
    );
  }
}

class _TaskThumb extends StatefulWidget {
  const _TaskThumb(
      {super.key,
      required this.attachment,
      required this.count,
      required this.canLoad,
      required this.loadBytes,
      required this.onTap,
      this.onMenu});

  final AttachmentRow attachment;
  final int count;
  final bool canLoad;
  final Future<Uint8List> Function() loadBytes;
  final VoidCallback onTap;
  final void Function(Offset pos)? onMenu;

  @override
  State<_TaskThumb> createState() => _TaskThumbState();
}

class _TaskThumbState extends State<_TaskThumb> {
  Future<Uint8List>? _bytes;

  @override
  void initState() {
    super.initState();
    if (widget.canLoad) {
      _bytes = widget.loadBytes();
    }
  }

  @override
  void didUpdateWidget(covariant _TaskThumb old) {
    super.didUpdateWidget(old);
    if (old.attachment.blobHash != widget.attachment.blobHash) {
      _bytes = widget.canLoad ? widget.loadBytes() : null;
    } else if (_bytes == null && widget.canLoad) {
      _bytes = widget.loadBytes();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const size = TLayout.taskThumbSize;
    final fallback =
        Icon(Icons.broken_image_outlined, size: 18, color: scheme.onSurfaceVariant);
    final future = _bytes;
    Widget content;
    if (future == null) {
      content = Icon(Icons.cloud_download_outlined,
          size: 18, color: scheme.onSurfaceVariant);
    } else {
      content = FutureBuilder<Uint8List>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2));
          }
          final bytes = snap.data;
          if (snap.hasError || bytes == null || bytes.isEmpty) {
            return fallback;
          }
          return Image.memory(bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth:
                  (size * MediaQuery.devicePixelRatioOf(context)).round(),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback);
        },
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: TSpacing.sm),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPressStart: widget.onMenu == null
              ? null
              : (d) => widget.onMenu!(d.globalPosition),
          onSecondaryTapUp: widget.onMenu == null
              ? null
              : (d) => widget.onMenu!(d.globalPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TRadius.sm),
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(
                  color: scheme.surfaceContainerHigh,
                  child: Center(child: content),
                ),
                if (widget.count > 1)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: TSpacing.xs),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(TRadius.sm)),
                      ),
                      child: Text('${widget.count}',
                          style: TextStyle(
                              fontSize: 10,
                              color: scheme.onSurfaceVariant)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
