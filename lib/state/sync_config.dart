class SyncConfig {
  const SyncConfig({
    required this.backend,
    this.webdavUrl = '',
    this.webdavUser = '',
    this.webdavPass = '',
    this.s3Endpoint = '',
    this.s3Bucket = '',
    this.s3Region = '',
    this.s3AccessKey = '',
    this.s3SecretKey = '',
    this.s3Prefix = 'todo/',
    this.s3PathStyle = false,
    this.retentionDays = 90,
    this.lossProtect = true,
  });

  final String backend;
  final String webdavUrl;
  final String webdavUser;
  final String webdavPass;
  final String s3Endpoint;
  final String s3Bucket;
  final String s3Region;
  final String s3AccessKey;
  final String s3SecretKey;
  final String s3Prefix;
  final bool s3PathStyle;
  final int retentionDays;
  final bool lossProtect;

  SyncConfig copyWith({String? webdavUrl, String? s3Prefix}) => SyncConfig(
        backend: backend,
        webdavUrl: webdavUrl ?? this.webdavUrl,
        webdavUser: webdavUser,
        webdavPass: webdavPass,
        s3Endpoint: s3Endpoint,
        s3Bucket: s3Bucket,
        s3Region: s3Region,
        s3AccessKey: s3AccessKey,
        s3SecretKey: s3SecretKey,
        s3Prefix: s3Prefix ?? this.s3Prefix,
        s3PathStyle: s3PathStyle,
        retentionDays: retentionDays,
        lossProtect: lossProtect,
      );

  Map<String, Object?> toJson() => {
        'backend': backend,
        'webdavUrl': webdavUrl,
        'webdavUser': webdavUser,
        'webdavPass': webdavPass,
        's3Endpoint': s3Endpoint,
        's3Bucket': s3Bucket,
        's3Region': s3Region,
        's3AccessKey': s3AccessKey,
        's3SecretKey': s3SecretKey,
        's3Prefix': s3Prefix,
        's3PathStyle': s3PathStyle,
        'retentionDays': retentionDays,
        'lossProtect': lossProtect,
      };

  factory SyncConfig.fromJson(Map<String, Object?> json) => SyncConfig(
        backend: json['backend'] as String,
        webdavUrl: json['webdavUrl'] as String? ?? '',
        webdavUser: json['webdavUser'] as String? ?? '',
        webdavPass: json['webdavPass'] as String? ?? '',
        s3Endpoint: json['s3Endpoint'] as String? ?? '',
        s3Bucket: json['s3Bucket'] as String? ?? '',
        s3Region: json['s3Region'] as String? ?? '',
        s3AccessKey: json['s3AccessKey'] as String? ?? '',
        s3SecretKey: json['s3SecretKey'] as String? ?? '',
        s3Prefix: json['s3Prefix'] as String? ?? 'todo/',
        s3PathStyle: json['s3PathStyle'] as bool? ?? false,
        retentionDays: (json['retentionDays'] as num?)?.toInt() ?? 90,
        lossProtect: json['lossProtect'] as bool? ?? true,
      );
}

String normalizeWebdavUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty) {
    return url;
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme.isEmpty) {
    return url;
  }
  final path = uri.path.replaceAll('/', '');
  if (path.isEmpty) {
    return uri.replace(path: '/todo/').toString();
  }
  if (uri.host == 'dav.jianguoyun.com' && path == 'dav') {
    return uri.replace(path: '/dav/todo/').toString();
  }
  return url;
}

String normalizeS3Prefix(String raw) {
  final prefix = raw.trim();
  if (prefix.isEmpty || RegExp(r'^/+$').hasMatch(prefix)) {
    return 'todo/';
  }
  return prefix;
}

SyncConfig normalizeSyncConfig(SyncConfig c) => c.copyWith(
      webdavUrl: normalizeWebdavUrl(c.webdavUrl),
      s3Prefix: normalizeS3Prefix(c.s3Prefix),
    );
