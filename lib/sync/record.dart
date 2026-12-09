class SyncRecord {
  const SyncRecord({
    required this.table,
    required this.id,
    required this.deleted,
    required this.updatedAt,
    required this.deviceId,
    required this.payload,
  });

  final String table;
  final String id;
  final bool deleted;
  final int updatedAt;
  final String deviceId;
  final Map<String, Object?> payload;

  String get key => '$table/$id';

  bool winsOver(SyncRecord other) {
    if (updatedAt != other.updatedAt) {
      return updatedAt > other.updatedAt;
    }
    return deviceId.compareTo(other.deviceId) > 0;
  }

  Map<String, Object?> toJson() => {
        'table': table,
        'id': id,
        'deleted': deleted,
        'updatedAt': updatedAt,
        'deviceId': deviceId,
        'payload': payload,
      };

  factory SyncRecord.fromJson(Map<String, Object?> json) => SyncRecord(
        table: json['table'] as String,
        id: json['id'] as String,
        deleted: json['deleted'] as bool? ?? false,
        updatedAt: (json['updatedAt'] as num).toInt(),
        deviceId: json['deviceId'] as String,
        payload:
            (json['payload'] as Map?)?.cast<String, Object?>() ?? const {},
      );
}
