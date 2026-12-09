import 'dart:convert';
import 'dart:typed_data';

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
    final bytes = await getBytes(key);
    return bytes == null ? null : utf8.decode(bytes);
  }

  @override
  Future<Uint8List?> getBytes(String key) async {
    final res = await _request('GET', _objectUrl(key));
    if (res.statusCode == 404) {
      return null;
    }
    if (res.statusCode != 200) {
      throw SyncBackendException('s3 get $key ${_errorBody(res)}',
          statusCode: res.statusCode);
    }
    return res.bodyBytes;
  }

  @override
  Future<void> put(String key, String body) =>
      putBytes(key, Uint8List.fromList(utf8.encode(body)));

  @override
  Future<void> putBytes(String key, Uint8List bytes) async {
    final res = await _request('PUT', _objectUrl(key), body: bytes);
    if (res.statusCode != 200) {
      throw SyncBackendException('s3 put $key ${_errorBody(res)}',
          statusCode: res.statusCode);
    }
  }

  @override
  Future<bool> exists(String key) async {
    final res = await _request('HEAD', _objectUrl(key));
    if (res.statusCode == 404) {
      return false;
    }
    if (res.statusCode != 200) {
      throw SyncBackendException('s3 head $key', statusCode: res.statusCode);
    }
    return true;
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
  Future<List<String>> listDeviceIds() =>
      _list('${SyncLayout.devicesRoot}/', dirs: true);

  @override
  Future<List<String>> listBlobs() =>
      _list('${SyncLayout.blobsRoot}/', dirs: false);

  Future<List<String>> _list(String relativePrefix,
      {required bool dirs}) async {
    final names = <String>[];
    String? token;
    final fullPrefix = '$_prefix$relativePrefix';
    while (true) {
      final query = {
        'list-type': '2',
        'prefix': fullPrefix,
        'delimiter': '/',
        'continuation-token': ?token,
      };
      final res = await _request('GET', _bucketUrl(query));
      if (res.statusCode == 404) {
        return [];
      }
      if (res.statusCode != 200) {
        throw SyncBackendException('s3 list $relativePrefix ${_errorBody(res)}',
            statusCode: res.statusCode);
      }
      final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
      if (dirs) {
        for (final cp
            in doc.findAllElements('CommonPrefixes', namespaceUri: '*')) {
          final p = cp.getElement('Prefix', namespaceUri: '*')?.innerText;
          if (p == null || !p.startsWith(fullPrefix)) {
            continue;
          }
          final id = p.substring(fullPrefix.length).replaceAll('/', '');
          if (id.isNotEmpty) {
            names.add(id);
          }
        }
      } else {
        for (final c in doc.findAllElements('Contents', namespaceUri: '*')) {
          final k = c.getElement('Key', namespaceUri: '*')?.innerText;
          if (k == null || !k.startsWith(fullPrefix)) {
            continue;
          }
          final name = k.substring(fullPrefix.length);
          if (name.isNotEmpty && !name.contains('/')) {
            names.add(name);
          }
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
    return names;
  }
}
