import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool get imageMenuAlbumFirst =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

List<PopupMenuEntry<String>> imageMenuItems(BuildContext context,
    {required bool showSaveAll, bool showDelete = true}) {
  const copy = PopupMenuItem(value: 'copy', child: Text('复制'));
  const quickSave = PopupMenuItem(value: 'quickSave', child: Text('保存'));
  return [
    if (imageMenuAlbumFirst) ...[quickSave, copy] else ...[copy, quickSave],
    if (showSaveAll)
      const PopupMenuItem(value: 'quickSaveAll', child: Text('保存全部图片')),
    const PopupMenuItem(value: 'save', child: Text('另存为')),
    if (showDelete)
      PopupMenuItem(
          value: 'delete',
          child: Text('删除',
              style: TextStyle(color: Theme.of(context).colorScheme.error))),
  ];
}