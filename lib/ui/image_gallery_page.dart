import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/app_log.dart';
import '../core/file_actions.dart';
import '../core/image_copy.dart';
import '../core/quick_save.dart';
import '../data/db.dart';

class ImageGalleryPage extends StatefulWidget {
  const ImageGalleryPage({
    super.key,
    required this.images,
    required this.initialIndex,
    required this.loadBytes,
    this.quickSave,
    this.copyImage,
    this.saveFileAs,
    this.deleteImage,
    this.readSavedDir,
    this.writeSavedDir,
  });

  final List<AttachmentRow> images;
  final int initialIndex;
  final Future<Uint8List> Function(AttachmentRow row) loadBytes;
  final QuickImageSaveFn? quickSave;
  final WriteClipboardImageFn? copyImage;
  final SaveAttachmentAsFn? saveFileAs;
  final Future<void> Function(AttachmentRow row)? deleteImage;
  final Future<String?> Function()? readSavedDir;
  final Future<void> Function(String dir)? writeSavedDir;

  @override
  State<ImageGalleryPage> createState() => _ImageGalleryPageState();
}

class _ImageGalleryPageState extends State<ImageGalleryPage> {
  late final PageController _controller;
  late final List<AttachmentRow> _images;
  late int _index;
  final Map<String, Future<Uint8List>> _bytes = {};
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    _images = List.of(widget.images);
    _index = widget.initialIndex.clamp(0, _images.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<Uint8List> _pageBytes(int i) {
    final a = _images[i];
    return _bytes.putIfAbsent(a.id, () => widget.loadBytes(a));
  }

  void _snack(String msg) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  Future<Uint8List?> _actionBytes(AttachmentRow a) async {
    try {
      return await widget.loadBytes(a);
    } catch (err) {
      logError('fail, 画廊取图片字节失败, name: ${a.name}, err: $err');
      _snack('图片下载失败');
      return null;
    }
  }

  Future<void> _copyImage(AttachmentRow a) async {
    final bytes = await _actionBytes(a);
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
    final bytes = await _actionBytes(a);
    if (bytes == null || !mounted) {
      return;
    }
    try {
      final savedDir = await widget.readSavedDir?.call();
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
    await _saveAs(a, bytes: bytes);
  }

  Future<void> _saveAs(AttachmentRow a, {Uint8List? bytes}) async {
    final data = bytes ?? await _actionBytes(a);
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
        await widget.writeSavedDir?.call(dir);
      }
      _snack('已保存');
    } catch (err) {
      logError('fail, 附件另存为失败, name: ${a.name}, err: $err');
      _snack('保存失败');
    }
  }

  Future<void> _quickSaveAllImages() async {
    final images = List.of(_images);
    final savedDir = await widget.readSavedDir?.call();
    var ok = 0;
    final failNames = <String>[];
    for (final a in images) {
      Uint8List? bytes;
      try {
        bytes = await widget.loadBytes(a);
      } catch (err) {
        logError('fail, 保存全部图片取字节失败, name: ${a.name}, err: $err');
      }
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

  Future<void> _deleteImage(AttachmentRow a) async {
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
    await widget.deleteImage!(a);
    if (!mounted) {
      return;
    }
    final i = _images.indexWhere((x) => x.id == a.id);
    if (i < 0) {
      return;
    }
    setState(() {
      _images.removeAt(i);
      _bytes.remove(a.id);
      if (_images.isEmpty) {
        return;
      }
      if (_index > i) {
        _index--;
      } else if (_index >= _images.length) {
        _index = _images.length - 1;
      }
    });
    if (_images.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.hasClients) {
        _controller.jumpToPage(_index);
      }
    });
  }

  Future<void> _menu(Offset pos) async {
    if (_acting || _images.isEmpty) {
      return;
    }
    final a = _images[_index];
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'copy', child: Text('复制')),
        const PopupMenuItem(value: 'quickSave', child: Text('保存')),
        if (_images.length > 1)
          const PopupMenuItem(value: 'quickSaveAll', child: Text('保存全部图片')),
        const PopupMenuItem(value: 'save', child: Text('另存为')),
        if (widget.deleteImage != null)
          PopupMenuItem(
              value: 'delete',
              child: Text('删除',
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error))),
      ],
    );
    if (!mounted || action == null) {
      return;
    }
    _acting = true;
    try {
      switch (action) {
        case 'copy':
          await _copyImage(a);
        case 'quickSave':
          await _quickSaveImage(a);
        case 'quickSaveAll':
          await _quickSaveAllImages();
        case 'save':
          await _saveAs(a);
        case 'delete':
          await _deleteImage(a);
      }
    } finally {
      _acting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _images.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        centerTitle: true,
        title: total > 1
            ? Text('${_index + 1}/$total',
                style:
                    const TextStyle(color: Colors.white70, fontSize: 16))
            : null,
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: total,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) {
          return GestureDetector(
            onLongPressStart: (d) => _menu(d.globalPosition),
            onSecondaryTapUp: (d) => _menu(d.globalPosition),
            child: FutureBuilder<Uint8List>(
            future: _pageBytes(i),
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
                return const Center(
                  child: Text('[图片加载失败]',
                      style: TextStyle(color: Colors.white54)),
                );
              }
              return InteractiveViewer(
                maxScale: 5,
                child: SizedBox.expand(
                  child: Image.memory(bytes,
                      fit: BoxFit.contain, gaplessPlayback: true),
                ),
              );
            },
            ),
          );
        },
      ),
    );
  }
}