import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/db.dart';

class ImageGalleryPage extends StatefulWidget {
  const ImageGalleryPage({
    super.key,
    required this.images,
    required this.initialIndex,
    required this.loadBytes,
  });

  final List<AttachmentRow> images;
  final int initialIndex;
  final Future<Uint8List> Function(AttachmentRow row) loadBytes;

  @override
  State<ImageGalleryPage> createState() => _ImageGalleryPageState();
}

class _ImageGalleryPageState extends State<ImageGalleryPage> {
  late final PageController _controller;
  late int _index;
  final Map<int, Future<Uint8List>> _bytes = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.images.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<Uint8List> _pageBytes(int i) => _bytes.putIfAbsent(
      i, () => widget.loadBytes(widget.images[i]));

  @override
  Widget build(BuildContext context) {
    final total = widget.images.length;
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
          return FutureBuilder<Uint8List>(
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
          );
        },
      ),
    );
  }
}