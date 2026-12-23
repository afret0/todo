import 'dart:async';

import 'package:flutter/gestures.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../core/clipboard_image.dart';
import '../core/file_actions.dart';
import '../core/image_copy.dart';
import '../core/image_names.dart';
import '../core/image_paste.dart';
import '../core/quick_save.dart';
import '../core/swipe_back.dart';
import '../data/db.dart';
import '../data/todo_service.dart';
import '../state/app_state.dart';
import '../state/sync_controller.dart';
import 'format.dart';
import 'image_gallery_page.dart';
import 'image_menu.dart';
import 'image_preview_controller.dart';
import 'theme.dart';

bool get _useNativeImagePreview =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

bool get _useGalleryImagePicker =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class TaskDetailPage extends StatefulWidget {
  const TaskDetailPage(
      {super.key,
      required this.service,
      required this.controller,
      required this.taskId,
      this.appState,
      this.focusTitleOnOpen = false,
      this.pickFiles,
      this.pickImages,
      this.openFile,
      this.saveFileAs,
      this.quickSave,
      this.copyImage,
      this.openImagePreview,
      this.readClipboardImage});

  final TodoService service;
  final SyncController controller;
  final String taskId;
  final AppState? appState;
  final bool focusTitleOnOpen;
  final PickAttachmentsFn? pickFiles;
  final PickAttachmentsFn? pickImages;
  final OpenAttachmentFn? openFile;
  final SaveAttachmentAsFn? saveFileAs;
  final QuickImageSaveFn? quickSave;
  final WriteClipboardImageFn? copyImage;
  final VoidCallback? openImagePreview;
  final ReadClipboardImageFn? readClipboardImage;

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage> {
  Widget _taskTextScope(Widget child) {
    final app = widget.appState;
    if (app == null || app.effectiveTaskFontScale == app.fontScale) {
      return child;
    }
    return Theme(
        data: taskTextThemeOf(Theme.of(context),
            appScale: app.fontScale, taskScale: app.effectiveTaskFontScale),
        child: child);
  }

  final _title = TextEditingController();
  final _notes = TextEditingController();
  final _titleFocus = FocusNode();
  final _notesFocus = FocusNode();
  final _stepController = TextEditingController();
  final _stepFocus = FocusNode();
  final _draftController = TextEditingController();
  final _draftFocus = FocusNode();
  String? _draftParentId;
  StreamSubscription<TaskRow?>? _sub;
  TaskRow? _row;
  bool _titleAutoSelectDone = false;
  Timer? _titleDebounce;
  Timer? _notesDebounce;
  DateTime? _titleFirstDirty;
  DateTime? _notesFirstDirty;
  final Set<String> _busyBlobs = {};
  final Set<String> _autoFetchTried = {};
  List<AttachmentRow> _attachments = const [];
  String? _hoverAttachmentId;

  TodoService get service => widget.service;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) {
        _flushTitle();
        final row = _row;
        if (row != null && _title.text.trim().isEmpty) {
          _title.text = row.title;
        }
      }
    });
    _notesFocus.addListener(() {
      if (!_notesFocus.hasFocus) {
        _flushNotes();
      }
    });
    _draftFocus.addListener(() {
      if (!_draftFocus.hasFocus) {
        _commitDraft();
      }
    });
    _sub = service.watchTask(widget.taskId).listen((row) {
      if (!mounted) {
        return;
      }
      if (row == null || row.deleted) {
        Navigator.of(context).maybePop();
        return;
      }
      setState(() {
        _row = row;
        if (!_titleFocus.hasFocus) {
          _title.text = row.title;
        }
        if (!_notesFocus.hasFocus) {
          _notes.text = row.notes ?? '';
        }
      });
      if (widget.focusTitleOnOpen && !_titleAutoSelectDone) {
        _titleAutoSelectDone = true;
        _title.value = TextEditingValue(
          text: row.title,
          selection:
              TextSelection(baseOffset: 0, extentOffset: row.title.length),
        );
      }
    });
  }

  @override
  void dispose() {
    _flushTitle();
    _flushNotes();
    _titleDebounce?.cancel();
    _notesDebounce?.cancel();
    _sub?.cancel();
    _title.dispose();
    _notes.dispose();
    _titleFocus.dispose();
    _notesFocus.dispose();
    _stepController.dispose();
    _stepFocus.dispose();
    _draftController.dispose();
    _draftFocus.dispose();
    super.dispose();
  }

  void _flushTitle() {
    _titleDebounce?.cancel();
    _titleDebounce = null;
    _titleFirstDirty = null;
    final row = _row;
    if (row == null) {
      return;
    }
    final v = _title.text.trim();
    if (v.isEmpty || v == row.title) {
      return;
    }
    service.setTitle(row, v);
  }

  void _flushNotes() {
    _notesDebounce?.cancel();
    _notesDebounce = null;
    _notesFirstDirty = null;
    final row = _row;
    if (row == null) {
      return;
    }
    final v = _notes.text.trim();
    final next = v.isEmpty ? null : v;
    if (next == row.notes) {
      return;
    }
    service.setNotes(row, next);
  }

  void _onTitleChanged(String _) {
    _titleFirstDirty ??= DateTime.now();
    _titleDebounce?.cancel();
    if (DateTime.now().difference(_titleFirstDirty!) >=
        const Duration(seconds: 3)) {
      _flushTitle();
      return;
    }
    _titleDebounce = Timer(const Duration(milliseconds: 500), _flushTitle);
  }

  void _onNotesChanged(String _) {
    _notesFirstDirty ??= DateTime.now();
    _notesDebounce?.cancel();
    if (DateTime.now().difference(_notesFirstDirty!) >=
        const Duration(seconds: 3)) {
      _flushNotes();
      return;
    }
    _notesDebounce = Timer(const Duration(milliseconds: 500), _flushNotes);
  }

  Future<void> _addStep() async {
    final title = _stepController.text.trim();
    final row = _row;
    if (title.isEmpty || row == null) {
      return;
    }
    await service.addStep(row.id, title);
    _stepController.clear();
    _stepFocus.requestFocus();
  }

  void _startDraft(String parentId) {
    _commitDraft();
    setState(() => _draftParentId = parentId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _draftParentId == parentId) {
        _draftFocus.requestFocus();
      }
    });
  }

  void _commitDraft() {
    final parent = _draftParentId;
    final row = _row;
    if (parent == null || row == null) {
      return;
    }
    final title = _draftController.text.trim();
    setState(() => _draftParentId = null);
    _draftController.clear();
    if (title.isEmpty) {
      return;
    }
    service.addStep(row.id, title, parentStepId: parent);
  }

  List<Widget> _stepTiles(List<StepRow> steps) {
    final childrenOf = <String?, List<StepRow>>{};
    for (final s in steps) {
      childrenOf.putIfAbsent(s.parentStepId, () => []).add(s);
    }
    final out = <Widget>[];
    void visit(StepRow s, int depth) {
      out.add(_StepTile(
          key: ValueKey('step-${s.id}'),
          service: service,
          step: s,
          depth: depth,
          onAddChild: () => _startDraft(s.id)));
      for (final c in childrenOf[s.id] ?? const <StepRow>[]) {
        visit(c, depth + 1);
      }
      if (_draftParentId == s.id) {
        out.add(_draftTile(depth + 1));
      }
    }

    for (final s in childrenOf[null] ?? const <StepRow>[]) {
      visit(s, 1);
    }
    return out;
  }

  Widget _draftTile(int depth) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('step-draft'),
      padding: EdgeInsets.fromLTRB(TSpacing.lg * depth, TSpacing.xs / 2,
          TSpacing.lg, TSpacing.xs / 2),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: TSpacing.sm, vertical: TSpacing.xs),
          child: Row(children: [
            IconButton(
              tooltip: '',
              visualDensity: VisualDensity.compact,
              onPressed: null,
              icon: Icon(Icons.circle_outlined,
                  size: 20, color: scheme.onSurfaceVariant),
            ),
            Expanded(
              child: _taskTextScope(TextField(
                controller: _draftController,
                focusNode: _draftFocus,
                maxLines: null,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  hintText: '子步骤',
                ),
                onSubmitted: (_) => _commitDraft(),
              )),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickDue() async {
    final row = _row;
    if (row == null) {
      return;
    }
    final initial = row.dueAt != null
        ? DateTime.fromMillisecondsSinceEpoch(row.dueAt!)
        : DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) {
      return;
    }
    await service.setDue(
        row, DateTime(picked.year, picked.month, picked.day).millisecondsSinceEpoch);
  }

  Future<void> _pickRemind() async {
    final row = _row;
    if (row == null) {
      return;
    }
    final initial = row.remindAt != null
        ? DateTime.fromMillisecondsSinceEpoch(row.remindAt!)
        : DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) {
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: row.remindAt != null
          ? TimeOfDay.fromDateTime(initial)
          : const TimeOfDay(hour: 9, minute: 0),
    );
    if (time == null) {
      return;
    }
    await service.setRemind(
        row,
        DateTime(picked.year, picked.month, picked.day, time.hour, time.minute)
            .millisecondsSinceEpoch);
  }

  String _repeatLabel(RepeatRule? rule) {
    if (rule == null) {
      return '不重复';
    }
    return switch (rule.type) {
      'daily' => '每天',
      'weekly' => '每周',
      'monthly' => '每月',
      'yearly' => '每年',
      _ => '不重复',
    };
  }

  Future<void> _pickRepeat() async {
    final row = _row;
    if (row == null) {
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('重复'),
        children: [
          for (final (key, label) in [
            ('none', '不重复'),
            ('daily', '每天'),
            ('weekly', '每周'),
            ('monthly', '每月'),
            ('yearly', '每年'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, key),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice == null) {
      return;
    }
    if (choice == 'none') {
      await service.setRepeat(row, null);
      return;
    }
    final base = row.dueAt != null
        ? DateTime.fromMillisecondsSinceEpoch(row.dueAt!)
        : DateTime.now();
    await service.setRepeat(
        row,
        RepeatRule(
            type: choice,
            weekdays: choice == 'weekly' ? [base.weekday] : const []));
  }

  Future<void> _pickList() async {
    final row = _row;
    if (row == null) {
      return;
    }
    final lists = await service.watchLists().first;
    if (!mounted) {
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('移动到清单'),
        children: [
          for (final l in lists)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, l.id),
              child: Text(l.title),
            ),
        ],
      ),
    );
    if (choice == null || choice == row.listId) {
      return;
    }
    await service.moveToList(row, choice);
  }

  Future<void> _delete() async {
    final row = _row;
    if (row == null) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('删除任务「${row.title}」？'),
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
    if (ok ?? false) {
      await service.deleteTask(row);
    }
  }

  void _snack(String msg) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  Future<void> _addAttachments() =>
      _pickAndAdd(widget.pickFiles ?? pickAttachments, '选择文件失败');

  Future<void> _addImages() => _pickAndAdd(
      widget.pickImages ?? pickImages, '选择图片失败',
      insertIndex: _imageInsertIndex);

  int _imageInsertIndex() {
    final imageIndices = [
      for (var i = 0; i < _attachments.length; i++)
        if (isImageName(_attachments[i].name)) i
    ];
    if (imageIndices.length >= 2) {
      return imageIndices[1];
    }
    if (imageIndices.length == 1) {
      return imageIndices.first + 1;
    }
    return _attachments.length;
  }

  Future<void> _pickAndAdd(PickAttachmentsFn pick, String pickFailMsg,
      {int Function()? insertIndex}) async {
    final row = _row;
    if (row == null) {
      return;
    }
    final List<PickedAttachment> picked;
    try {
      picked = await pick();
    } catch (err) {
      logError('fail, 选择附件失败, err: $err');
      _snack(pickFailMsg);
      return;
    }
    if (!mounted || picked.isEmpty) {
      return;
    }
    var index = insertIndex?.call();
    for (final f in picked) {
      final current = _row;
      if (!mounted || current == null || current.id != row.id) {
        logInfo('skip, 选文件期间任务已删除或页面关闭, 放弃添加附件, task: ${row.id}');
        return;
      }
      try {
        await service.addAttachment(
            taskId: row.id, name: f.name, bytes: f.bytes, insertIndex: index);
        if (index != null) {
          index++;
        }
      } on ArgumentError {
        _snack('「${f.name}」超过 25MB 上限');
      } catch (err) {
        logError('fail, 添加附件失败, name: ${f.name}, err: $err');
        _snack('添加附件失败');
      }
    }
  }

  Future<void> _pasteImage(Uint8List bytes) async {
    final row = _row;
    if (row == null) {
      return;
    }
    try {
      await service.addAttachment(
          taskId: row.id, name: pastedImageName(), bytes: bytes);
    } on ArgumentError {
      _snack('图片超过 25MB 上限');
      return;
    } catch (err) {
      logError('fail, 粘贴图片添加附件失败, task: ${row.id}, err: $err');
      _snack('添加附件失败');
      return;
    }
    if (!mounted) {
      return;
    }
    _snack('图片已附加');
  }

  Future<Uint8List?> _ensureBytes(AttachmentRow a) async {
    setState(() => _busyBlobs.add(a.blobHash));
    try {
      return await widget.controller.ensureBlob(a.blobHash);
    } catch (err) {
      if (widget.controller.configured) {
        logError('fail, 附件下载失败, attachment: ${a.id}, err: $err');
        _snack('附件下载失败');
      } else {
        _snack('未配置同步，无法下载该附件');
      }
      return null;
    } finally {
      if (mounted) {
        setState(() => _busyBlobs.remove(a.blobHash));
      }
    }
  }

  Future<void> _openAttachment(AttachmentRow a) async {
    if (_busyBlobs.contains(a.blobHash)) {
      return;
    }
    final bytes = await _ensureBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      await (widget.openFile ?? openAttachment)(bytes, a.name, a.blobHash);
    } catch (err) {
      logError('fail, 打开附件失败, name: ${a.name}, err: $err');
      _snack('打开附件失败');
    }
  }

  Future<void> _saveAttachmentAs(AttachmentRow a) async {
    if (_busyBlobs.contains(a.blobHash)) {
      return;
    }
    final bytes = await _ensureBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      final path = await (widget.saveFileAs ?? saveAttachmentAs)(bytes, a.name);
      if (path == null) {
        return;
      }
      final dir = saveDirOfPath(path);
      if (dir != null) {
        await widget.controller.store.setMeta('saveDir', dir);
      }
      _snack('已保存');
    } catch (err) {
      logError('fail, 附件另存为失败, name: ${a.name}, err: $err');
      _snack('保存失败');
    }
  }

  Future<void> _copyImage(AttachmentRow a) async {
    if (_busyBlobs.contains(a.blobHash)) {
      return;
    }
    final bytes = await _ensureBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      await (widget.copyImage ?? writeClipboardImage)(bytes);
      _snack('图片已复制');
    } catch (err) {
      logError('fail, 图片复制失败, name: ${a.name}, size: ${bytes.length}, err: $err');
      _snack('图片复制失败');
    }
  }

  Future<void> _quickSaveImage(AttachmentRow a) async {
    if (_busyBlobs.contains(a.blobHash)) {
      return;
    }
    final bytes = await _ensureBytes(a);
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
      logError('fail, 图片快速保存失败转另存为, name: ${a.name}, err: $err');
      if (!mounted) {
        return;
      }
    }
    await _saveAttachmentAs(a);
  }

  Future<void> _quickSaveAllImages() async {
    final images =
        _attachments.where((x) => isImageName(x.name)).toList();
    final savedDir = await widget.controller.store.meta('saveDir');
    var ok = 0;
    final failNames = <String>[];
    for (final a in images) {
      final bytes = _busyBlobs.contains(a.blobHash)
          ? null
          : await _ensureBytes(a);
      var saved = false;
      if (bytes != null && mounted) {
        try {
          saved = await (widget.quickSave ?? quickSaveImage)(bytes, a.name,
              savedDir: savedDir);
        } catch (err) {
          logError('fail, 保存全部图片单张失败, name: ${a.name}, err: $err');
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
    logInfo('skip, 保存全部图片部分失败, total: ${images.length}, '
        'ok: $ok, failNameL: $failNames');
    _snack('已保存 $ok 张，失败 ${failNames.length} 张');
  }

  Future<void> _openImage(AttachmentRow a) async {
    if (_busyBlobs.contains(a.blobHash)) {
      return;
    }
    final bytes = await _ensureBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    final images =
        _attachments.where((x) => isImageName(x.name)).toList();
    final index = images.indexWhere((x) => x.id == a.id);
    if (index < 0) {
      logInfo('skip, 图片不在当前附件列表退回单图画廊, attachment: ${a.id}');
      images
        ..clear()
        ..add(a);
    }
    final anchor = index < 0 ? 0 : index;
    if (widget.openImagePreview != null) {
      widget.openImagePreview!();
      return;
    }
    if (kIsWeb || _useNativeImagePreview) {
      try {
        await imagePreview.open(images, anchor, bytes,
            MediaQuery.of(context).size,
            loadBytes: (row) => widget.controller.ensureBlob(row.blobHash));
      } catch (err) {
        logError('fail, 打开图片预览窗失败, name: ${a.name}, err: $err');
        _snack('打开图片失败');
      }
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ImageGalleryPage(
        images: images,
        initialIndex: anchor,
        loadBytes: (row) => widget.controller.ensureBlob(row.blobHash),
        quickSave: widget.quickSave,
        copyImage: widget.copyImage,
        saveFileAs: widget.saveFileAs,
        deleteImage: service.deleteAttachment,
        readSavedDir: () => widget.controller.store.meta('saveDir'),
        writeSavedDir: (dir) =>
            widget.controller.store.setMeta('saveDir', dir),
      ),
    ));
  }

  Future<void> _deleteAttachment(AttachmentRow a) async {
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
    if (ok ?? false) {
      await service.deleteAttachment(a);
    }
  }

  Future<void> _attachmentMenu(AttachmentRow a, Offset pos) async {
    final isImage = isImageName(a.name);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: isImage
          ? imageMenuItems(context,
              showSaveAll:
                  _attachments.where((x) => isImageName(x.name)).length > 1)
          : [
              const PopupMenuItem(value: 'open', child: Text('打开')),
              const PopupMenuItem(value: 'save', child: Text('另存为')),
              PopupMenuItem(
                  value: 'delete',
                  child: Text('删除',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error))),
            ],
    );
    if (!mounted || action == null) {
      return;
    }
    switch (action) {
      case 'open':
        await _openAttachment(a);
      case 'copy':
        await _copyImage(a);
      case 'quickSave':
        await _quickSaveImage(a);
      case 'quickSaveAll':
        await _quickSaveAllImages();
      case 'save':
        await _saveAttachmentAs(a);
      case 'delete':
        await _deleteAttachment(a);
    }
  }

  IconData _fileIcon(String name) {
    final ext = name.split('.').last.toLowerCase();
    return switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'heic' =>
        Icons.image_outlined,
      'mp4' || 'mov' || 'avi' || 'mkv' => Icons.movie_outlined,
      'mp3' || 'wav' || 'm4a' || 'flac' => Icons.audio_file_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      'zip' || 'rar' || '7z' || 'tar' || 'gz' => Icons.folder_zip_outlined,
      'txt' || 'md' => Icons.description_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  void _prefetchImages(List<AttachmentRow> atts, Set<String> cached) {
    if (!widget.controller.configured) {
      return;
    }
    for (final a in atts) {
      if (!isImageName(a.name) ||
          cached.contains(a.blobHash) ||
          _busyBlobs.contains(a.blobHash) ||
          !_autoFetchTried.add(a.blobHash)) {
        continue;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_ensureBytes(a));
        }
      });
    }
  }

  Widget _dragFeedback(String name) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(TRadius.md),
      elevation: 4,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: TSpacing.md, vertical: TSpacing.sm),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.drag_handle,
                size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: TSpacing.sm),
            Flexible(
              child: Text(name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _attachmentDragHandle(int index, bool visible, String name,
      {required bool draggable}) {
    final scheme = Theme.of(context).colorScheme;
    final grip = GestureDetector(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(TSpacing.xs),
        child: Icon(Icons.drag_handle,
            size: 18, color: scheme.onSurfaceVariant),
      ),
    );
    final Widget child = draggable
        ? Draggable<int>(
            data: index,
            feedback: _dragFeedback(name),
            childWhenDragging: Opacity(opacity: 0.4, child: grip),
            child: grip,
          )
        : grip;
    return IgnorePointer(
      ignoring: !visible,
      child: Opacity(opacity: visible ? 1 : 0, child: child),
    );
  }

  void _reorderAttachment(int from, int to) {
    final atts = _attachments;
    if (from == to ||
        from < 0 ||
        from >= atts.length ||
        to < 0 ||
        to >= atts.length) {
      return;
    }
    final moved = atts[from];
    final rest = [...atts]..removeAt(from);
    final prev = to > 0 ? rest[to - 1] : null;
    final next = to < rest.length ? rest[to] : null;
    service.moveAttachment(moved, prev, next);
  }

  Widget _attachmentGroup(String taskId, {required bool images}) {
    return StreamBuilder<List<AttachmentRow>>(
      stream: service.watchAttachments(taskId),
      builder: (context, snap) {
        final atts = snap.data ?? const [];
        _attachments = atts;
        final indices = [
          for (var i = 0; i < atts.length; i++)
            if (isImageName(atts[i].name) == images) i
        ];
        if (indices.isEmpty) {
          return const SizedBox.shrink();
        }
        return StreamBuilder<Set<String>>(
          stream: service.watchCachedBlobHashes(),
          builder: (context, cachedSnap) {
            final cached = cachedSnap.data ?? const <String>{};
            _prefetchImages(atts, cached);
            return Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: TSpacing.lg, vertical: TSpacing.xs / 2),
              child: LayoutBuilder(builder: (context, c) {
                return Wrap(
                  spacing: TSpacing.sm,
                  runSpacing: TSpacing.xs,
                  children: [
                    for (final i in indices)
                      _attachmentTile(atts[i],
                          cached.contains(atts[i].blobHash), i, c.maxWidth),
                  ],
                );
              }),
            );
          },
        );
      },
    );
  }

  Widget _attachmentTile(
      AttachmentRow a, bool cached, int index, double rowWidth) {
    final mobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final wideDrag = !mobile;
    final handleVisible = mobile || _hoverAttachmentId == a.id;
    Widget tile;
    if (isImageName(a.name) && cached) {
      tile = _ImageAttachmentCard(
        attachment: a,
        loadBytes: () => widget.controller.ensureBlob(a.blobHash),
        onOpen: () => _openImage(a),
        onMenu: (pos) => _attachmentMenu(a, pos),
        dragHandle:
            _attachmentDragHandle(index, handleVisible, a.name,
                draggable: !wideDrag),
        wideDrag: wideDrag,
      );
    } else {
      tile = _fileAttachmentTile(
          a, cached, index, handleVisible, rowWidth, wideDrag);
    }
    if (wideDrag) {
      tile = Draggable<int>(
        data: index,
        feedback: _dragFeedback(a.name),
        childWhenDragging: Opacity(opacity: 0.4, child: tile),
        child: tile,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return KeyedSubtree(
      key: ValueKey('attachment-${a.id}'),
      child: MouseRegion(
        onEnter: (_) {
          if (_hoverAttachmentId != a.id) {
            setState(() => _hoverAttachmentId = a.id);
          }
        },
        onExit: (_) {
          if (_hoverAttachmentId == a.id) {
            setState(() => _hoverAttachmentId = null);
          }
        },
        child: DragTarget<int>(
          onWillAcceptWithDetails: (d) {
            final from = d.data;
            if (from == index || from < 0 || from >= _attachments.length) {
              return false;
            }
            return isImageName(_attachments[from].name) ==
                isImageName(a.name);
          },
          onAcceptWithDetails: (d) => _reorderAttachment(d.data, index),
          builder: (context, candidate, rejected) {
            return DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                    color: candidate.isNotEmpty
                        ? scheme.primary
                        : Colors.transparent,
                    width: 2),
                borderRadius: BorderRadius.circular(TRadius.md),
              ),
              position: DecorationPosition.foreground,
              child: tile,
            );
          },
        ),
      ),
    );
  }

  Widget _fileAttachmentTile(AttachmentRow a, bool cached, int index,
      bool handleVisible, double rowWidth, bool wideDrag) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _busyBlobs.contains(a.blobHash);
    return SizedBox(
      width: rowWidth,
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: BorderRadius.circular(TRadius.md),
          onTap: () => _openAttachment(a),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: TSpacing.lg, vertical: TSpacing.sm),
            child: Row(children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onSecondaryTapDown: (d) =>
                      _attachmentMenu(a, d.globalPosition),
                  onLongPressStart: wideDrag
                      ? null
                      : (d) => _attachmentMenu(a, d.globalPosition),
                  child: Row(children: [
                    Icon(_fileIcon(a.name),
                        size: 20, color: scheme.onSurfaceVariant),
                    const SizedBox(width: TSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(fmtBytes(a.size),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (busy)
                      const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                    else if (!cached)
                      Icon(Icons.cloud_download_outlined,
                          size: 18, color: scheme.onSurfaceVariant),
                  ]),
                ),
              ),
              _attachmentDragHandle(index, handleVisible, a.name,
                  draggable: !wideDrag),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _actionRow(
      {required IconData icon,
      required String label,
      required VoidCallback onTap,
      Widget? trailing,
      bool active = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: TSpacing.lg, vertical: TSpacing.xs / 2),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: BorderRadius.circular(TRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: TSpacing.lg, vertical: TSpacing.md),
            child: Row(children: [
              Icon(icon,
                  size: 20,
                  color: active ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: TSpacing.md),
              Expanded(
                  child: Text(label,
                      style: active
                          ? TextStyle(color: scheme.primary)
                          : null)),
              ?trailing,
            ]),
          ),
        ),
      ),
    );
  }

  Widget _clearButton(VoidCallback onClear) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      child: IconButton(
        tooltip: '',
        visualDensity: VisualDensity.compact,
        onPressed: onClear,
        icon: const Icon(Icons.close, size: 18),
      ),
    );
  }

  void _closePage() {
    _flushTitle();
    _flushNotes();
    _commitDraft();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBackScope(onBack: _closePage, child: _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    final row = _row;
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closePage,
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('任务')),
        body: row == null
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: TSpacing.xl),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          TSpacing.lg, TSpacing.lg, TSpacing.sm, TSpacing.sm),
                      child: Row(children: [
                        IconButton(
                          tooltip: '',
                          onPressed: () => service.toggleComplete(row),
                          icon: Icon(
                              row.completedAt != null
                                  ? Icons.check_circle
                                  : Icons.circle_outlined,
                              color: row.completedAt != null
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant),
                        ),
                        Expanded(
                          child: ImagePasteScope(
                            isLive: () => mounted && _titleFocus.hasFocus,
                            onImage: _pasteImage,
                            readImage: widget.readClipboardImage,
                            child: _taskTextScope(Builder(
                              builder: (context) => TextField(
                                controller: _title,
                                focusNode: _titleFocus,
                                autofocus: widget.focusTitleOnOpen,
                                maxLines: null,
                                textInputAction: TextInputAction.done,
                                style: Theme.of(context).textTheme.titleLarge,
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  hintText: '任务标题',
                                ),
                                onChanged: _onTitleChanged,
                              ),
                            )),
                          ),
                        ),
                        IconButton(
                          tooltip: '',
                          onPressed: () => service.toggleImportant(row),
                          icon: Icon(
                              row.important ? Icons.star : Icons.star_border,
                              color: row.important
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant),
                        ),
                      ]),
                    ),
                    _attachmentGroup(row.id, images: true),
                    StreamBuilder<List<StepRow>>(
                      stream: service.watchSteps(row.id),
                      builder: (context, snap) {
                        final steps = snap.data ?? const [];
                        return _taskTextScope(
                            Column(children: _stepTiles(steps)));
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: TSpacing.lg, vertical: TSpacing.xs / 2),
                      child: _taskTextScope(TextField(
                        controller: _stepController,
                        focusNode: _stepFocus,
                        maxLines: null,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          hintText: '添加步骤',
                          prefixIcon: Icon(Icons.add),
                        ),
                        onSubmitted: (_) => _addStep(),
                      )),
                    ),
                    _actionRow(
                      icon: Icons.wb_sunny_outlined,
                      label: row.myDayOn == service.todayMs
                          ? '已加入我的一天'
                          : '加入我的一天',
                      active: row.myDayOn == service.todayMs,
                      onTap: () => service.setMyDay(
                          row, row.myDayOn != service.todayMs),
                    ),
                    _actionRow(
                      icon: Icons.event_outlined,
                      label: row.dueAt == null
                          ? '添加到期日期'
                          : '到期 ${fmtDay(row.dueAt!)}',
                      active: row.dueAt != null,
                      onTap: _pickDue,
                      trailing: row.dueAt == null
                          ? null
                          : _clearButton(() => service.setDue(row, null)),
                    ),
                    _actionRow(
                      icon: Icons.notifications_outlined,
                      label: row.remindAt == null
                          ? '提醒我'
                          : '提醒 ${fmtDateTime(row.remindAt!)}',
                      active: row.remindAt != null,
                      onTap: _pickRemind,
                      trailing: row.remindAt == null
                          ? null
                          : _clearButton(() => service.setRemind(row, null)),
                    ),
                    _actionRow(
                      icon: Icons.repeat,
                      label: '重复 · ${_repeatLabel(RepeatRule.decode(row.repeatRule))}',
                      active: row.repeatRule != null,
                      onTap: _pickRepeat,
                    ),
                    StreamBuilder<List<TaskListRow>>(
                      stream: service.watchLists(),
                      builder: (context, snap) {
                        final lists = snap.data ?? const [];
                        final current = lists
                            .where((l) => l.id == row.listId)
                            .firstOrNull;
                        return _actionRow(
                          icon: Icons.format_list_bulleted,
                          label: '清单 · ${current?.title ?? ''}',
                          onTap: _pickList,
                        );
                      },
                    ),
                    _attachmentGroup(row.id, images: false),
                    if (_useGalleryImagePicker)
                      _actionRow(
                        icon: Icons.image_outlined,
                        label: '添加图片',
                        onTap: _addImages,
                      ),
                    _actionRow(
                      icon: Icons.attach_file,
                      label: '添加附件',
                      onTap: _addAttachments,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          TSpacing.lg, TSpacing.md, TSpacing.lg, TSpacing.xs),
                      child: ImagePasteScope(
                        isLive: () => mounted && _notesFocus.hasFocus,
                        onImage: _pasteImage,
                        readImage: widget.readClipboardImage,
                        child: _taskTextScope(TextField(
                          controller: _notes,
                          focusNode: _notesFocus,
                          maxLines: null,
                          decoration: const InputDecoration(
                            hintText: '添加备注',
                            alignLabelWithHint: true,
                          ),
                          onChanged: _onNotesChanged,
                        )),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          TSpacing.lg, TSpacing.lg, TSpacing.lg, TSpacing.sm),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                              foregroundColor: scheme.error),
                          onPressed: _delete,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('删除任务'),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          TSpacing.lg, TSpacing.sm, TSpacing.lg, TSpacing.sm),
                      child: Text(
                        '创建于 ${fmtDay(row.createdAt)}',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _ImageAttachmentCard extends StatefulWidget {
  const _ImageAttachmentCard({
    required this.attachment,
    required this.loadBytes,
    required this.onOpen,
    required this.onMenu,
    required this.dragHandle,
    required this.wideDrag,
  });

  final AttachmentRow attachment;
  final Future<Uint8List> Function() loadBytes;
  final VoidCallback onOpen;
  final void Function(Offset globalPosition) onMenu;
  final Widget dragHandle;
  final bool wideDrag;

  @override
  State<_ImageAttachmentCard> createState() => _ImageAttachmentCardState();
}

class _ImageAttachmentCardState extends State<_ImageAttachmentCard> {
  static const double _maxW = 220;
  static const double _minH = 60;
  static const double _maxH = 300;
  static const double _defaultRatio = 0.75;

  Future<Uint8List>? _bytes;
  double _ratio = _defaultRatio;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final future = widget.loadBytes();
    setState(() {
      _bytes = future;
    });
    future.then((bytes) async {
      try {
        final info = await decodeImageFromList(bytes);
        if (mounted && info.width > 0 && info.height > 0) {
          setState(() => _ratio = info.height / info.width);
        }
        info.dispose();
      } catch (err) {
        logError('fail, 解析缩略图尺寸失败用默认比例, '
            'attachment: ${widget.attachment.id}, err: $err');
      }
    }).catchError((Object err) {
      logError('fail, 缩略图字节读取失败, '
          'attachment: ${widget.attachment.id}, err: $err');
    });
  }

  (int?, int?) _coverCacheSize(double boxW, double boxH, double dpr) {
    final imgW = 1 / _ratio;
    const imgH = 1.0;
    final heightDriven = imgW * boxH >= imgH * boxW;
    if (heightDriven) {
      return (null, math.max(1, (boxH * dpr).round()));
    }
    return (math.max(1, (boxW * dpr).round()), null);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = (_maxW * _ratio).clamp(_minH, _maxH).toDouble();
    final (cw, ch) = _coverCacheSize(
        _maxW, height, MediaQuery.devicePixelRatioOf(context));
    final future = _bytes;
    Widget content;
    if (future == null) {
      content = const SizedBox.shrink();
    } else {
      content = FutureBuilder<Uint8List>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(
              child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2)),
            );
          }
          final bytes = snap.data ?? Uint8List(0);
          if (snap.hasError || bytes.isEmpty) {
            return Center(
              child: Text('[图片加载失败]',
                  style: TextStyle(color: scheme.onSurfaceVariant)),
            );
          }
          return Image.memory(
            bytes,
            width: _maxW,
            height: height,
            cacheWidth: cw,
            cacheHeight: ch,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => Center(
              child: Text('[图片加载失败]',
                  style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          );
        },
      );
    }
    return SizedBox(
      width: _maxW,
      height: height,
      child: Stack(children: [
        Positioned.fill(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
              onLongPressStart: widget.wideDrag
                  ? null
                  : (d) => widget.onMenu(d.globalPosition),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(TRadius.md),
                child: content,
              ),
            ),
          ),
        ),
        Positioned(
          top: TSpacing.xs,
          right: TSpacing.xs,
          child: Material(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(TRadius.sm),
            child: widget.dragHandle,
          ),
        ),
      ]),
    );
  }
}

class _StepTile extends StatefulWidget {
  const _StepTile(
      {super.key,
      required this.service,
      required this.step,
      required this.depth,
      required this.onAddChild});

  final TodoService service;
  final StepRow step;
  final int depth;
  final VoidCallback onAddChild;

  @override
  State<_StepTile> createState() => _StepTileState();
}

class _StepTileState extends State<_StepTile> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  Timer? _debounce;
  bool _retired = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.step.title);
    _focus.addListener(() {
      if (!_focus.hasFocus) {
        _flush();
        if (_controller.text.trim().isEmpty) {
          _controller.text = widget.step.title;
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant _StepTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && oldWidget.step.title != widget.step.title) {
      _controller.text = widget.step.title;
    }
  }

  @override
  void dispose() {
    _flush();
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _flush() {
    _debounce?.cancel();
    _debounce = null;
    if (_retired) {
      return;
    }
    final v = _controller.text.trim();
    if (v.isEmpty || v == widget.step.title) {
      return;
    }
    widget.service.renameStep(widget.step, v);
  }

  void _delete() {
    _retired = true;
    _debounce?.cancel();
    _debounce = null;
    widget.service.deleteStep(widget.step);
  }

  Future<void> _menu(Offset pos) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        if (widget.depth < TodoService.maxStepDepth)
          const PopupMenuItem(value: 'add', child: Text('添加子步骤')),
        PopupMenuItem(
            value: 'delete',
            child: Text('删除',
                style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ],
    );
    if (!mounted || action == null) {
      return;
    }
    switch (action) {
      case 'add':
        widget.onAddChild();
      case 'delete':
        _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final completed = widget.step.completedAt != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(TSpacing.lg * widget.depth,
          TSpacing.xs / 2, TSpacing.lg, TSpacing.xs / 2),
      child: Listener(
        onPointerDown: (d) {
          if (d.buttons == kSecondaryButton) {
            _menu(d.position);
          }
        },
        child: GestureDetector(
        onLongPressStart: (d) => _menu(d.globalPosition),
        child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: TSpacing.sm, vertical: TSpacing.xs),
          child: Row(children: [
            IconButton(
              tooltip: '',
              visualDensity: VisualDensity.compact,
              onPressed: () => widget.service.toggleStep(widget.step),
              icon: Icon(
                  completed ? Icons.check_circle : Icons.circle_outlined,
                  size: 20,
                  color:
                      completed ? scheme.primary : scheme.onSurfaceVariant),
            ),
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                maxLines: null,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                ),
                style: completed
                    ? TextStyle(
                        decoration: TextDecoration.lineThrough,
                        color: scheme.onSurfaceVariant)
                    : null,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce =
                      Timer(const Duration(milliseconds: 500), _flush);
                },
              ),
            ),
            Focus(
              canRequestFocus: false,
              skipTraversal: true,
              child: IconButton(
                tooltip: '',
                visualDensity: VisualDensity.compact,
                onPressed: _delete,
                icon: Icon(Icons.close,
                    size: 18, color: scheme.onSurfaceVariant),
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
