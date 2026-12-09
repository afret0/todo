import 'dart:convert';

import 'package:crypto/crypto.dart';

class SigV4Signer {
  SigV4Signer({
    required this.accessKey,
    required this.secretKey,
    required this.region,
    this.service = 's3',
  });

  final String accessKey;
  final String secretKey;
  final String region;
  final String service;

  Map<String, String> signedHeaders({
    required String method,
    required Uri url,
    required List<int> body,
    required DateTime nowUtc,
    Map<String, String> extraHeaders = const {},
  }) {
    final amzDate = _amzDate(nowUtc);
    final dateStamp = amzDate.substring(0, 8);
    final payloadHash = sha256.convert(body).toString();
    final headers = <String, String>{
      'host': _hostHeader(url),
      'x-amz-content-sha256': payloadHash,
      'x-amz-date': amzDate,
      for (final e in extraHeaders.entries) e.key.toLowerCase(): e.value.trim(),
    };
    final signedNames = headers.keys.toList()..sort();
    final canonicalHeaders =
        signedNames.map((name) => '$name:${headers[name]}\n').join();
    final signedHeadersField = signedNames.join(';');
    final canonicalRequest = [
      method,
      _canonicalPath(url),
      _canonicalQuery(url),
      canonicalHeaders,
      signedHeadersField,
      payloadHash,
    ].join('\n');
    final scope = '$dateStamp/$region/$service/aws4_request';
    final stringToSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      sha256.convert(utf8.encode(canonicalRequest)).toString(),
    ].join('\n');
    var key = _hmac(utf8.encode('AWS4$secretKey'), dateStamp);
    key = _hmac(key, region);
    key = _hmac(key, service);
    key = _hmac(key, 'aws4_request');
    final signature = Hmac(sha256, key).convert(utf8.encode(stringToSign));
    return {
      'x-amz-date': amzDate,
      'x-amz-content-sha256': payloadHash,
      'Authorization': 'AWS4-HMAC-SHA256 Credential=$accessKey/$scope, '
          'SignedHeaders=$signedHeadersField, Signature=$signature',
      ...extraHeaders,
    };
  }

  static String _hostHeader(Uri url) =>
      url.hasPort ? '${url.host}:${url.port}' : url.host;

  static String _canonicalPath(Uri url) => url.path.isEmpty ? '/' : url.path;

  static String _canonicalQuery(Uri url) {
    final params = url.queryParametersAll;
    final keys = params.keys.toList()..sort();
    final pairs = <String>[];
    for (final key in keys) {
      final values = [...params[key]!]..sort();
      for (final value in values) {
        pairs.add('${uriEncode(key)}=${uriEncode(value)}');
      }
    }
    return pairs.join('&');
  }

  static String uriEncode(String input) => Uri.encodeComponent(input)
      .replaceAll('!', '%21')
      .replaceAll("'", '%27')
      .replaceAll('(', '%28')
      .replaceAll(')', '%29')
      .replaceAll('*', '%2A')
      .replaceAll('%7E', '~');

  static List<int> _hmac(List<int> key, String data) =>
      Hmac(sha256, key).convert(utf8.encode(data)).bytes;

  static String _amzDate(DateTime utc) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
        'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  }
}
