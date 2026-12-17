import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo/sync/webdav_backend.dart';

void main() {
  WebDavBackend backendWith(MockClient client) => WebDavBackend(
        baseUrl: 'https://dav.example.com/dav/todo/',
        username: 'u',
        password: 'p',
        client: client,
      );

  test('GET 404 返回 null, 200 按 utf8 解码且带 Basic 认证', () async {
    String? auth;
    final backend = backendWith(MockClient((req) async {
      auth = req.headers['Authorization'];
      if (req.url.path.endsWith('missing')) {
        return http.Response('', 404);
      }
      return http.Response.bytes(utf8.encode('中文内容'), 200);
    }));

    expect(await backend.get('devices/dev-a/missing'), isNull);
    expect(await backend.get('devices/dev-a/head.json'), '中文内容');
    expect(auth, 'Basic ${base64Encode(utf8.encode('u:p'))}');
  });

  test('PUT 409 时逐级 MKCOL 后重试', () async {
    final calls = <String>[];
    final backend = backendWith(MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.method == 'MKCOL') {
        return http.Response('', 201);
      }
      if (req.method == 'PUT') {
        final putCount = calls.where((c) => c.startsWith('PUT')).length;
        return http.Response('', putCount == 1 ? 409 : 201);
      }
      return http.Response('', 500);
    }));

    await backend.put('devices/dev-a/seg-000000000001.jsonl', 'x');

    expect(calls, [
      'PUT /dav/todo/devices/dev-a/seg-000000000001.jsonl',
      'MKCOL /dav/todo/devices/',
      'MKCOL /dav/todo/devices/dev-a/',
      'PUT /dav/todo/devices/dev-a/seg-000000000001.jsonl',
    ]);
  });

  test('ensureDeviceDir 同实例只 MKCOL 一次, 后续调用零请求', () async {
    final calls = <String>[];
    final backend = backendWith(MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      return http.Response('', 405);
    }));

    await backend.ensureDeviceDir('dev-a');
    await backend.ensureDeviceDir('dev-a');
    await backend.ensureDeviceDir('dev-b');

    expect(calls, [
      'MKCOL /dav/todo/devices/',
      'MKCOL /dav/todo/devices/dev-a/',
      'MKCOL /dav/todo/devices/',
      'MKCOL /dav/todo/devices/dev-b/',
    ]);
  });

  test('PROPFIND Depth1 解析设备目录, 过滤文件与自身', () async {
    const body = '<?xml version="1.0" encoding="utf-8"?>'
        '<d:multistatus xmlns:d="DAV:">'
        '<d:response><d:href>/dav/todo/devices/</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>'
        '<d:response><d:href>/dav/todo/devices/dev-a/</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>'
        '<d:response><d:href>https://dav.example.com/dav/todo/devices/dev-b/</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>'
        '<d:response><d:href>/dav/todo/devices/stray.txt</d:href>'
        '<d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat></d:response>'
        '</d:multistatus>';
    String? depth;
    String? method;
    final backend = backendWith(MockClient((req) async {
      method = req.method;
      depth = req.headers['Depth'];
      return http.Response.bytes(utf8.encode(body), 207);
    }));

    final ids = await backend.listDeviceIds();

    expect(method, 'PROPFIND');
    expect(depth, '1');
    expect(ids, ['dev-a', 'dev-b']);
  });

  test('blob 二进制 PUT/GET 往返, exists 用 PROPFIND Depth0', () async {
    final bytes = Uint8List.fromList([0, 1, 2, 250, 255]);
    Uint8List? putBody;
    String? depth;
    final backend = backendWith(MockClient((req) async {
      if (req.method == 'PUT') {
        putBody = Uint8List.fromList(req.bodyBytes);
        return http.Response('', 201);
      }
      if (req.method == 'GET') {
        return http.Response.bytes(bytes, 200);
      }
      if (req.method == 'PROPFIND') {
        depth = req.headers['Depth'];
        if (req.url.path.endsWith('missing')) {
          return http.Response('', 404);
        }
        return http.Response.bytes(utf8.encode('<d:multistatus xmlns:d="DAV:"/>'), 207);
      }
      return http.Response('', 500);
    }));

    await backend.putBytes('blobs/h1', bytes);
    expect(putBody, bytes);
    expect(await backend.getBytes('blobs/h1'), bytes);
    expect(await backend.exists('blobs/h1'), isTrue);
    expect(depth, '0');
    expect(await backend.exists('blobs/missing'), isFalse);
  });

  test('listBlobs 只列举 blobs/ 一层文件, 过滤目录与自身', () async {
    const body = '<?xml version="1.0" encoding="utf-8"?>'
        '<d:multistatus xmlns:d="DAV:">'
        '<d:response><d:href>/dav/todo/blobs/</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>'
        '<d:response><d:href>/dav/todo/blobs/h1</d:href>'
        '<d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat></d:response>'
        '<d:response><d:href>/dav/todo/blobs/h2</d:href>'
        '<d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat></d:response>'
        '<d:response><d:href>/dav/todo/blobs/sub/</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>'
        '</d:multistatus>';
    String? path;
    final backend = backendWith(MockClient((req) async {
      path = req.url.path;
      return http.Response.bytes(utf8.encode(body), 207);
    }));

    expect(await backend.listBlobs(), ['h1', 'h2']);
    expect(path, '/dav/todo/blobs/');
  });
}
