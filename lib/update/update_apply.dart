bool hasQuarantineMark(String xattrOutput) => xattrOutput
    .split('\n')
    .any((l) => l.trim().endsWith('com.apple.quarantine'));

String? macAppBundlePath(String executablePath) {
  final idx = executablePath.indexOf('.app/');
  if (idx < 0) return null;
  return executablePath.substring(0, idx + 4);
}

String macInstallScript({required int pid, required String stagingPath}) =>
    '#!/bin/sh\n'
    'while kill -0 $pid 2>/dev/null; do sleep 0.3; done\n'
    'rm -rf /Applications/todo.app\n'
    'cp -R "$stagingPath/todo.app" /Applications/todo.app\n'
    'xattr -dr com.apple.quarantine /Applications/todo.app 2>/dev/null || :\n'
    'open /Applications/todo.app\n'
    'rm -rf "$stagingPath"\n';
