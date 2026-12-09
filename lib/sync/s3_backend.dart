import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'backend.dart';
import 'layout.dart';
import 's3_signer.dart';

class S3Backend implements SyncBackend {
  S3Backend({
    required this._endpoint,
    required this.bucket,
    required String region,
    required String accessKey,
    required String secretKey,
    String prefix = '',
    this._pathStyle = false,
    http.Client? client,
    DateTime Function()? clock,
  })  : _prefix = prefix.isEmpty || prefix.endsWith('/') ? prefix : '$prefix/',
        _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now,
        _signer = SigV4Signer(
            accessKey: accessKey, secretKey: secretKey, region: region);

  final Uri _endpoint;
  final String bucket;
  final String _prefix;
  final bool _pathStyle;
  final http.Client _client;
  final DateTime Function() _clock;
  final SigV4Signer _signer;

  @override
  String get label => 's3';

  Uri _objectUrl(String key) {
    final fullKey = '$_prefix$key';
    if (_pathStyle) {
      return _endpoint.replace(path: '/$bucket/$fullKey');
    }
    return _endpoint.replace(
        host: '$bucket.${_endpoint.host}', path: '/$fullKey');
  }

  Uri _bucketUrl(Map<String, String> query) {
    if (_pathStyle) {
      return _endpoint.replace(path: '/$bucket/', queryParameters: query);
    }
    return _endpoint.replace(
        host: '$bucket.${_endpoint.host}', path: '/', queryParameters: query);
  }

  Future<http.Response> _request(String method, Uri url,
      {List<int> body = const []}) async {
    final headers = _signer.signedHeaders(
        method: method, url: url, body: body, nowUtc: _clock().toUtc());
    final req = http.Request(method, url);
    req.headers.addAll(headers);
    req.bodyBytes = body;
    return http.Response.fromStream(await _client.send(req));
  }

  String _errorBody(http.Response res) {
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    return text.length > 200 ? text.substring(0, 200) : text;
  }

  @override
  Future<String?> get(String key) async {
    final res = await _request('GET', _objectUrl(key));
    if (res.statusCode == 404) {
      return null;
    }
    if (res.statusCode != 200) {
      throw SyncBackendException('s3 get $key ${_errorBody(res)}',
          statusCode: res.statusCode);
    }
    return utf8.decode(res.bodyBytes);
  }

  @override
  Future<void> put(String key, String body) async {
    final res =
        await _request('PUT', _objectUrl(key), body: utf8.encode(body));
    if (res.statusCode != 200) {
      throw SyncBackendException('s3 put $key ${_errorBody(res)}',
          statusCode: res.statusCode);
    }
  }

  @override
  Future<void> delete(String key) async {
    final res = await _request('DELETE', _objectUrl(key));
    final code = res.statusCode;
    if (code == 200 || code == 204 || code == 404) {
      return;
    }
    throw SyncBackendException('s3 delete $key ${_errorBody(res)}',
        statusCode: code);
  }

  @override
  Future<void> ensureDeviceDir(String deviceId) async {}

  @override
  Future<List<String>> listDeviceIds() async {
    final ids = <String>[];
    String? token;
    final devicePrefix = '$_prefix${SyncLayout.devicesRoot}/';
    while (true) {
      final query = {
        'list-type': '2',
        'prefix': devicePrefix,
        'delimiter': '/',
        'continuation-token': ?token,
      };
      final res = await _request('GET', _bucketUrl(query));
      if (res.statusCode == 404) {
        return [];
      }
      if (res.statusCode != 200) {
        throw SyncBackendException('s3 list devices ${_errorBody(res)}',
            statusCode: res.statusCode);
      }
      final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
      for (final cp
          in doc.findAllElements('CommonPrefixes', namespaceUri: '*')) {
        final p = cp.getElement('Prefix', namespaceUri: '*')?.innerText;
        if (p == null || !p.startsWith(devicePrefix)) {
          continue;
        }
        final id = p.substring(devicePrefix.length).replaceAll('/', '');
        if (id.isNotEmpty) {
          ids.add(id);
        }
      }
      final truncated = doc
              .findAllElements('IsTruncated', namespaceUri: '*')
              .firstOrNull
              ?.innerText ==
          'true';
      if (!truncated) {
        break;
      }
      token = doc
          .findAllElements('NextContinuationToken', namespaceUri: '*')
          .firstOrNull
          ?.innerText;
      if (token == null || token.isEmpty) {
        break;
      }
    }
    return ids;
  }
}
