import 'dart:convert';

import 'record.dart';

class SyncHead {
  const SyncHead({
    required this.latestSeq,
    this.baselineSeq = 0,
    this.compactAt = 0,
  });

  final int latestSeq;
  final int baselineSeq;
  final int compactAt;

  Map<String, Object?> toJson() => {
        'v': 1,
        'latestSeq': latestSeq,
        'baselineSeq': baselineSeq,
        'compactAt': compactAt,
      };

  factory SyncHead.fromJson(Map<String, Object?> json) => SyncHead(
        latestSeq: (json['latestSeq'] as num).toInt(),
        baselineSeq: (json['baselineSeq'] as num?)?.toInt() ?? 0,
        compactAt: (json['compactAt'] as num?)?.toInt() ?? 0,
      );
}

class SyncLayout {
  static const String devicesRoot = 'devices';
  static const String blobsRoot = 'blobs';

  static String blobKey(String hash) => '$blobsRoot/$hash';

  static String headKey(String deviceId) => '$devicesRoot/$deviceId/head.json';

  static String segmentKey(String deviceId, int seq) =>
      '$devicesRoot/$deviceId/seg-${_pad(seq)}.jsonl';

  static String baselineKey(String deviceId, int seq) =>
      '$devicesRoot/$deviceId/baseline-${_pad(seq)}.json';

  static String _pad(int seq) => seq.toString().padLeft(12, '0');

  static String encodeHead(SyncHead head) => jsonEncode(head.toJson());

  static SyncHead decodeHead(String body) =>
      SyncHead.fromJson((jsonDecode(body) as Map).cast<String, Object?>());

  static String encodeSegment(List<SyncRecord> records) =>
      '${records.map((r) => jsonEncode(r.toJson())).join('\n')}\n';

  static List<SyncRecord> decodeSegment(String body) => body
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .map((line) =>
          SyncRecord.fromJson((jsonDecode(line) as Map).cast<String, Object?>()))
      .toList();

  static String encodeBaseline(List<SyncRecord> records, int at) => jsonEncode({
        'v': 1,
        'at': at,
        'records': records.map((r) => r.toJson()).toList(),
      });

  static List<SyncRecord> decodeBaseline(String body) =>
      ((jsonDecode(body) as Map)['records'] as List)
          .map((r) => SyncRecord.fromJson((r as Map).cast<String, Object?>()))
          .toList();
}
