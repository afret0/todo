String fmtDay(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  if (d.year != now.year) {
    return '${d.year}年${d.month}月${d.day}日';
  }
  return '${d.month}月${d.day}日';
}

String fmtDateTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${fmtDay(ms)} ${two(d.hour)}:${two(d.minute)}';
}
