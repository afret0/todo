import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/swipe_back.dart';
import '../data/db.dart';
import '../data/todo_service.dart';
import 'theme.dart';

int archiveDaysLeft(int archivedAt, int retentionDays, int nowMs) {
  final leftMs = archivedAt + retentionDays * 86400000 - nowMs;
  return leftMs <= 0 ? 0 : (leftMs + 86399999) ~/ 86400000;
}

class ArchivedListsPage extends StatefulWidget {
  const ArchivedListsPage(
      {super.key, required this.service, required this.retentionDays});

  final TodoService service;
  final int retentionDays;

  @override
  State<ArchivedListsPage> createState() => _ArchivedListsPageState();
}

class _ArchivedListsPageState extends State<ArchivedListsPage> {
  final _pageFocus = FocusNode();

  @override
  void dispose() {
    _pageFocus.dispose();
    super.dispose();
  }

  Future<void> _rowMenu(TaskListRow list, Offset pos) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: const [
        PopupMenuItem(value: 'restore', child: Text('恢复')),
      ],
    );
    if (!mounted || action != 'restore') {
      return;
    }
    await widget.service.unarchiveList(list);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('已恢复「${list.title}」'),
          duration: const Duration(seconds: 2)));
    }
  }

  Widget _row(TaskListRow list, int taskCount) {
    final scheme = Theme.of(context).colorScheme;
    final days = archiveDaysLeft(list.archivedAt!, widget.retentionDays,
        DateTime.now().millisecondsSinceEpoch);
    final countdown = days <= 0 ? '即将自动清理' : '$days 天后自动清理';
    return Padding(
      key: ValueKey('archived-${list.id}'),
      padding: const EdgeInsets.symmetric(
          horizontal: TSpacing.lg, vertical: TSpacing.xs / 2),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(TRadius.md),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: BorderRadius.circular(TRadius.md),
          onTap: () => Navigator.of(context).pop(list.id),
          onSecondaryTapDown: (d) => _rowMenu(list, d.globalPosition),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: TSpacing.lg, vertical: TSpacing.md),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: (d) => _rowMenu(list, d.globalPosition),
              child: Row(children: [
              Icon(Icons.archive_outlined,
                  size: 20, color: scheme.onSurfaceVariant),
              const SizedBox(width: TSpacing.md),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(list.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: TSpacing.xs / 2),
                      Text('$taskCount 个任务 · $countdown',
                          style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant)),
                    ]),
              ),
            ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SwipeBackScope(
        onBack: () => Navigator.of(context).maybePop(),
        child: _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        child: Scaffold(
        appBar: AppBar(
          title: const Text('已归档'),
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
          child: StreamBuilder<List<TaskListRow>>(
            stream: widget.service.watchArchivedLists(),
            builder: (context, snap) {
              final lists = snap.data ?? const <TaskListRow>[];
              if (lists.isEmpty) {
                return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.archive_outlined,
                        size: 40, color: scheme.onSurfaceVariant),
                    const SizedBox(height: TSpacing.md),
                    Text('暂无已归档清单',
                        style: TextStyle(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: TSpacing.xs),
                    Text('清单任务全部完成后，右键清单可归档',
                        style: TextStyle(
                            fontSize: 12, color: scheme.onSurfaceVariant)),
                  ]),
                );
              }
              return StreamBuilder<List<TaskRow>>(
                stream: widget.service.watchTasks('all'),
                builder: (context, taskSnap) {
                  final counts = <String, int>{};
                  for (final t in taskSnap.data ?? const <TaskRow>[]) {
                    counts[t.listId] = (counts[t.listId] ?? 0) + 1;
                  }
                  return ListView(
                    padding:
                        const EdgeInsets.symmetric(vertical: TSpacing.sm),
                    children: [
                      for (final l in lists) _row(l, counts[l.id] ?? 0),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
      ),
    );
  }
}