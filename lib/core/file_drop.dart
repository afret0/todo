import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_log.dart';

class DroppedFile {
  const DroppedFile(
      {required this.name, required this.size, required this.read});

  final String name;
  final int size;
  final Future<Uint8List> Function() read;
}

typedef DroppedFilesHandler = Future<void> Function(List<DroppedFile> files);

bool get _dropSupported =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux;

class FileDrop extends StatelessWidget {
  const FileDrop({super.key, required this.onFiles, required this.child});

  final DroppedFilesHandler onFiles;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!_dropSupported) {
      return child;
    }
    return DropTarget(
      onDragDone: (details) => _dispatch(details.files),
      child: child,
    );
  }

  Future<void> _dispatch(List<DropItem> items) async {
    final files = <DroppedFile>[];
    for (final item in items) {
      if (item is DropItemDirectory) {
        logInfo('skip, 拖入的是文件夹不递归, name: ${item.name}');
        continue;
      }
      files.add(DroppedFile(
        name: item.name,
        size: await item.length(),
        read: () => _readItem(item),
      ));
    }
    if (files.isEmpty) {
      return;
    }
    await onFiles(files);
  }

  Future<Uint8List> _readItem(DropItem item) async {
    final bookmark = item.extraAppleBookmark;
    var scoped = false;
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.macOS &&
        bookmark != null &&
        bookmark.isNotEmpty) {
      scoped = await DesktopDrop.instance
          .startAccessingSecurityScopedResource(bookmark: bookmark);
      if (!scoped) {
        logInfo('skip, 拖入文件安全书签授权未生效仍尝试读取, name: ${item.name}');
      }
    }
    try {
      return await item.readAsBytes();
    } finally {
      if (scoped) {
        await DesktopDrop.instance
            .stopAccessingSecurityScopedResource(bookmark: bookmark!);
      }
    }
  }
}
