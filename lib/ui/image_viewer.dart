import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const Color imageViewerBackground = Color(0xFF111111);

class ImagePreviewView extends StatefulWidget {
  const ImagePreviewView({
    super.key,
    required this.bytes,
    required this.onClose,
    this.index = 0,
    this.total = 1,
    this.onNav,
    this.onMenuAction,
  });

  final Uint8List bytes;
  final VoidCallback onClose;
  final int index;
  final int total;
  final ValueChanged<int>? onNav;
  final Future<String?> Function(String action)? onMenuAction;

  @override
  State<ImagePreviewView> createState() => _ImagePreviewViewState();
}

class _ImagePreviewViewState extends State<ImagePreviewView> {
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  Future<void> _menu(Offset pos) async {
    final onMenuAction = widget.onMenuAction;
    if (onMenuAction == null || _acting) {
      return;
    }
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        const PopupMenuItem(value: 'copy', child: Text('复制')),
        const PopupMenuItem(value: 'quickSave', child: Text('保存')),
        if (widget.total > 1)
          const PopupMenuItem(value: 'quickSaveAll', child: Text('保存全部图片')),
        const PopupMenuItem(value: 'save', child: Text('另存为')),
        PopupMenuItem(
            value: 'delete',
            child: Text('删除',
                style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ],
    );
    if (!mounted || action == null) {
      return;
    }
    _acting = true;
    try {
      final message = await onMenuAction(action);
      if (!mounted || message == null || message.isEmpty) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
    } finally {
      _acting = false;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return _nav(-1);
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      return _nav(1);
    }
    return false;
  }

  bool _nav(int dir) {
    final onNav = widget.onNav;
    if (onNav == null || widget.total <= 1) {
      return false;
    }
    final target = widget.index + dir;
    if (target < 0 || target >= widget.total) {
      return false;
    }
    onNav(dir);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final hasGallery = widget.total > 1 && widget.onNav != null;
    final canPrev = hasGallery && widget.index > 0;
    final canNext = hasGallery && widget.index < widget.total - 1;
    return ColoredBox(
      color: imageViewerBackground,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onSecondaryTapUp: (d) => _menu(d.globalPosition),
              onLongPressStart: (d) => _menu(d.globalPosition),
              child: InteractiveViewer(
                maxScale: 5,
                child: SizedBox.expand(
                  child: Image.memory(
                    widget.bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const Center(
                      child: Text('[图片加载失败]',
                          style: TextStyle(color: Colors.white54)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (hasGallery) ...[
            Positioned(
              left: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: PreviewNavButton(
                  icon: Icons.chevron_left,
                  enabled: canPrev,
                  onTap: () => widget.onNav!(-1),
                ),
              ),
            ),
            Positioned(
              right: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: PreviewNavButton(
                  icon: Icons.chevron_right,
                  enabled: canNext,
                  onTap: () => widget.onNav!(1),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(
                child: PreviewCounterChip(
                    index: widget.index, total: widget.total),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PreviewNavButton extends StatelessWidget {
  const PreviewNavButton({
    super.key,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: enabled ? 0.35 : 0.15),
          ),
          child: Icon(
            icon,
            size: 28,
            color: Colors.white.withValues(alpha: enabled ? 1 : 0.3),
          ),
        ),
      ),
    );
  }
}

class PreviewCounterChip extends StatelessWidget {
  const PreviewCounterChip({super.key, required this.index, required this.total});

  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '${index + 1}/$total',
        style: const TextStyle(fontSize: 13, color: Colors.white70),
      ),
    );
  }
}