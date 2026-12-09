import 'dart:typed_data';

import 'file_actions_io.dart'
    if (dart.library.js_interop) 'file_actions_web.dart' as impl;

class PickedAttachment {
  const PickedAttachment({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

typedef PickAttachmentsFn = Future<List<PickedAttachment>> Function();
typedef OpenAttachmentFn = Future<void> Function(
    Uint8List bytes, String name, String hash);
typedef SaveAttachmentAsFn = Future<bool?> Function(
    Uint8List bytes, String name);

Future<List<PickedAttachment>> pickAttachments() => impl.pickAttachments();

Future<void> openAttachment(Uint8List bytes, String name, String hash) =>
    impl.openAttachment(bytes, name, hash);

Future<bool?> saveAttachmentAs(Uint8List bytes, String name) =>
    impl.saveAttachmentAs(bytes, name);