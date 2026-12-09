import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

void logInfo(String message) {
  developer.log(message, name: 'todo');
  if (kDebugMode) {
    debugPrint(message);
  }
}

void logError(String message) {
  developer.log(message, name: 'todo', level: 1000);
  if (kDebugMode) {
    debugPrint(message);
  }
}
