import 'dart:typed_data';

import 'clipboard_image_io.dart'
    if (dart.library.js_interop) 'clipboard_image_web.dart' as impl;

typedef ReadClipboardImageFn = Future<Uint8List?> Function();

Future<Uint8List?> readClipboardImage() => impl.readClipboardImagePlatform();
