import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_log.dart';
import 'clipboard_image.dart';

String pastedImageName([DateTime? at]) {
  final n = at ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '粘贴图片-${n.year}${two(n.month)}${two(n.day)}'
      '-${two(n.hour)}${two(n.minute)}${two(n.second)}.png';
}

class ImageFirstPasteAction extends Action<PasteTextIntent> {
  ImageFirstPasteAction({
    required this.readImage,
    required this.onImage,
    required this.isLive,
  });

  final ReadClipboardImageFn readImage;
  final void Function(Uint8List bytes) onImage;
  final bool Function() isLive;

  @override
  Object? invoke(PasteTextIntent intent, [BuildContext? context]) {
    final Action<Intent>? fallback = callingAction;
    _run(intent, fallback);
    return null;
  }

  Future<void> _run(PasteTextIntent intent, Action<Intent>? fallback) async {
    if (defaultTargetPlatform != TargetPlatform.macOS &&
        defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.linux &&
        !kIsWeb) {
      fallback?.invoke(intent);
      return;
    }
    Uint8List? bytes;
    try {
      bytes = await readImage();
    } catch (err) {
      logError('fail, 剪贴板图片读取失败走文本粘贴, err: $err');
    }
    if (!isLive()) {
      logInfo('skip, 读剪贴板期间输入框已失焦或页面关闭, 丢弃本次粘贴');
      return;
    }
    if (bytes != null && bytes.isNotEmpty) {
      onImage(bytes);
      return;
    }
    fallback?.invoke(intent);
  }
}

class ImagePasteScope extends StatelessWidget {
  const ImagePasteScope({
    super.key,
    required this.isLive,
    required this.onImage,
    required this.child,
    this.readImage,
  });

  final bool Function() isLive;
  final void Function(Uint8List bytes) onImage;
  final ReadClipboardImageFn? readImage;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        PasteTextIntent: ImageFirstPasteAction(
          readImage: readImage ?? readClipboardImage,
          onImage: onImage,
          isLive: isLive,
        ),
      },
      child: child,
    );
  }
}
