import 'dart:typed_data';

import 'package:pasteboard/pasteboard.dart';

Future<Uint8List?> readClipboardImagePlatform() => Pasteboard.image;
