import 'dart:typed_data';

bool webPreviewPopupOpen() => false;

void setWebPreviewNavHandler(void Function(int dir)? handler) {}

void setWebPreviewActionHandler(void Function(String action)? handler) {}

void webPreviewActionDone(String message) {}

void openWebPreviewPopup(
  Uint8List bytes,
  int width,
  int height,
  String title, {
  int index = 0,
  int total = 1,
}) =>
    throw UnsupportedError('web preview popup on io');

void closeWebPreviewPopup() {}