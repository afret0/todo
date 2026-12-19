import 'dart:convert';
import 'dart:typed_data';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_log.dart';
import 'ui/image_preview_controller.dart';
import 'ui/image_viewer.dart';

class ImagePreviewApp extends StatefulWidget {
  const ImagePreviewApp({super.key, required this.arguments});

  final String arguments;

  @override
  State<ImagePreviewApp> createState() => _ImagePreviewAppState();
}

class _ImagePreviewAppState extends State<ImagePreviewApp> {
  Uint8List _bytes = Uint8List(0);
  int _index = 0;
  int _total = 1;

  @override
  void initState() {
    super.initState();
    _applyArgs(_parseArgs(widget.arguments));
    WindowController.fromCurrentEngine().then((controller) {
      controller.setWindowMethodHandler((call) async {
        if (call.method == 'todo-image') {
          final args = (call.arguments as Map).cast<String, dynamic>();
          setState(() => _applyArgs(args));
        }
        return null;
      });
    });
    previewActionChannel.setMethodCallHandler((call) async => null).catchError(
        (Object err) {
      logError('fail, 预览窗菜单通道注册失败, err: $err');
    });
  }

  static Map<String, dynamic> _parseArgs(String arguments) {
    try {
      return (jsonDecode(arguments) as Map).cast<String, dynamic>();
    } catch (err) {
      logError('fail, 预览窗参数解析失败, err: $err');
      return <String, dynamic>{};
    }
  }

  void _applyArgs(Map<String, dynamic> args) {
    _bytes = _decodeArgs(args);
    _index = args['index'] as int? ?? 0;
    _total = args['total'] as int? ?? 1;
  }

  static Uint8List _decodeArgs(Map<String, dynamic> args) {
    try {
      return base64Decode(args['bytes'] as String? ?? '');
    } catch (err) {
      logError('fail, 预览窗图片字节解析失败, err: $err');
      return Uint8List(0);
    }
  }

  void _requestClose() {
    previewControlChannel.invokeMethod('todo-close').catchError((Object err) {
      logError('fail, 预览窗关闭请求发送失败, err: $err');
    });
  }

  void _requestNav(int dir) {
    previewControlChannel
        .invokeMethod('todo-nav', <String, dynamic>{'dir': dir}).catchError(
            (Object err) {
      logError('fail, 预览窗翻页请求发送失败, err: $err');
    });
  }

  Future<String?> _requestMenuAction(String action) async {
    try {
      final result = await previewActionChannel
          .invokeMethod<Map>('todo-menu', <String, dynamic>{'action': action});
      return result?['message'] as String?;
    } catch (err) {
      logError('fail, 预览窗菜单动作请求失败, action: $action, err: $err');
      return '操作失败';
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: imageViewerBackground,
        body: ImagePreviewView(
          bytes: _bytes,
          onClose: _requestClose,
          index: _index,
          total: _total,
          onNav: _requestNav,
          onMenuAction: _requestMenuAction,
        ),
      ),
    );
  }
}