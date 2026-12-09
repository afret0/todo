import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'backend.dart';
import 'layout.dart';

class WebDavBackend implements SyncBackend {
  WebDavBackend({
    required String baseUrl,
    required String username,
    required String password,
    http.Client? client,
  })  : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
        _auth = 'Basic ${base64Encode(utf8.encode('$username:$password'))}',
        _client = client ?? http.Client();

  final Uri _base;
  final String _auth;
  final http.Client _client;

  @override
  String get label => 'webdav';

  Uri _url(String key) => _base.resolve(key);

  Map<String, String> _headers([Map<String, String> extra = const {}]) =>
      {'Authorization': _auth, ...extra};

  Future<http.Response> _send(
    String method,
    Uri url, {
    Map<String, String> extraHeaders = const {},
    List<int>? body,
  }) async {
    final req = http.Request(method, url);
    req.headers.addAll(_headers(extraHeaders));
    if (body != null) {
      req.bodyBytes = body;
    }
    return http.Response.fromStream(await _client.send(req));
  }

  @override
  Future<String?> get(String key) async {
    final res = await _send('GET', _url(key));
    if (res.statusCode == 404) {
      return null;
    }
    if (res.statusCode != 200) {
      throw SyncBackendException('webdav get $key', statusCode: res.statusCode);
    }
    return utf8.decode(res.bodyBytes);
  }

  @override
  Future<void> put(String key, String body) async {
    var res = await _send(
      'PUT',
      _url(key),
      extraHeaders: {'Content-Type': 'application/octet-stream'},
      body: utf8.encode(body),
    );
    if (res.statusCode == 409) {
      await _ensureCollections(key);
      res = await _send(
        'PUT',
        _url(key),
        extraHeaders: {'Content-Type': 'application/octet-stream'},
        body: utf8.encode(body),
      );
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw SyncBackendException('webdav put $key', statusCode: res.statusCode);
    }
  }

  Future<void> _mkcol(String key) async {
    final res = await _send('MKCOL', _url(key));
    final code = res.statusCode;
    if (code == 201 || code == 405 || code == 301) {
      return;
    }
    throw SyncBackendException('webdav mkcol $key', statusCode: code);
  }

  Future<void> _ensureCollections(String key) async {
    final parts = key.split('/')..removeLast();
    var path = '';
    for (final part in parts) {
      path = path.isEmpty ? part : '$path/$part';
      await _mkcol('$path/');
    }
  }

  @override
  Future<void> ensureDeviceDir(String deviceId) =>
      _ensureCollections(SyncLayout.headKey(deviceId));

  @override
  Future<void> delete(String key) async {
    final res = await _send('DELETE', _url(key));
    final code = res.statusCode;
    if (code == 404 || (code >= 200 && code < 300)) {
      return;
    }
    throw SyncBackendException('webdav delete $key', statusCode: code);
  }

  @override
  Future<List<String>> listDeviceIds() async {
    final dirUrl = _url('${SyncLayout.devicesRoot}/');
    final res = await _send(
      'PROPFIND',
      dirUrl,
      extraHeaders: {'Depth': '1', 'Content-Type': 'application/xml; charset=utf-8'},
      body: utf8.encode(
        '<?xml version="1.0"?>'
        '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>',
      ),
    );
    if (res.statusCode == 404) {
      return [];
    }
    if (res.statusCode != 207) {
      throw SyncBackendException('webdav propfind devices',
          statusCode: res.statusCode);
    }
    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final dirPath = dirUrl.path.replaceAll(RegExp(r'/+$'), '');
    final ids = <String>[];
    for (final response
        in doc.findAllElements('response', namespaceUri: '*')) {
      final href = response.getElement('href', namespaceUri: '*')?.innerText;
      if (href == null) {
        continue;
      }
      final path = Uri.decodeComponent(Uri.parse(href.trim()).path)
          .replaceAll(RegExp(r'/+$'), '');
      if (path.isEmpty || path == dirPath) {
        continue;
      }
      final isCollection = response
          .findAllElements('collection', namespaceUri: '*')
          .isNotEmpty;
      if (!isCollection) {
        continue;
      }
      ids.add(path.split('/').last);
    }
    return ids;
  }
}
