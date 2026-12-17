import 'dart:convert';
import 'dart:typed_data';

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
  final Set<String> _deviceDirsReady = {};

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
    final bytes = await getBytes(key);
    return bytes == null ? null : utf8.decode(bytes);
  }

  @override
  Future<Uint8List?> getBytes(String key) async {
    final res = await _send('GET', _url(key));
    if (res.statusCode == 404) {
      return null;
    }
    if (res.statusCode != 200) {
      throw SyncBackendException('webdav get $key', statusCode: res.statusCode);
    }
    return res.bodyBytes;
  }

  @override
  Future<void> put(String key, String body) =>
      putBytes(key, Uint8List.fromList(utf8.encode(body)));

  @override
  Future<void> putBytes(String key, Uint8List bytes) async {
    var res = await _send(
      'PUT',
      _url(key),
      extraHeaders: {'Content-Type': 'application/octet-stream'},
      body: bytes,
    );
    if (res.statusCode == 409) {
      await _ensureCollections(key);
      res = await _send(
        'PUT',
        _url(key),
        extraHeaders: {'Content-Type': 'application/octet-stream'},
        body: bytes,
      );
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw SyncBackendException('webdav put $key', statusCode: res.statusCode);
    }
  }

  @override
  Future<bool> exists(String key) async {
    final res = await _send(
      'PROPFIND',
      _url(key),
      extraHeaders: {'Depth': '0', 'Content-Type': 'application/xml; charset=utf-8'},
      body: utf8.encode(
        '<?xml version="1.0"?>'
        '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>',
      ),
    );
    if (res.statusCode == 404) {
      return false;
    }
    if (res.statusCode != 207) {
      throw SyncBackendException('webdav exists $key',
          statusCode: res.statusCode);
    }
    return true;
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
  Future<void> ensureDeviceDir(String deviceId) async {
    if (_deviceDirsReady.contains(deviceId)) {
      return;
    }
    await _ensureCollections(SyncLayout.headKey(deviceId));
    _deviceDirsReady.add(deviceId);
  }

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
  Future<List<String>> listDeviceIds() =>
      _propfindChildren('${SyncLayout.devicesRoot}/', collections: true);

  @override
  Future<List<String>> listBlobs() =>
      _propfindChildren('${SyncLayout.blobsRoot}/', collections: false);

  Future<List<String>> _propfindChildren(String dirKey,
      {required bool collections}) async {
    final dirUrl = _url(dirKey);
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
      throw SyncBackendException('webdav propfind $dirKey',
          statusCode: res.statusCode);
    }
    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final dirPath = dirUrl.path.replaceAll(RegExp(r'/+$'), '');
    final names = <String>[];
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
      if (isCollection != collections) {
        continue;
      }
      names.add(path.split('/').last);
    }
    return names;
  }
}
