import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo/sync/s3_backend.dart';

void main() {
  test('virtual-host URL 与 SigV4 头', () async {
    late http.Request captured;
    final backend = S3Backend(
      endpoint: Uri.parse('https://oss-cn-test.aliyuncs.com'),
      bucket: 'bkt',
      region: 'cn-test',
      accessKey: 'ak',
      secretKey: 'sk',
      prefix: 'todo',
      clock: () => DateTime.utc(2026, 12, 9),
      client: MockClient((req) async {
        captured = req;
        return http.Response('body', 200);
      }),
    );

    final body = await backend.get('devices/dev-a/head.json');

    expect(body, 'body');
    expect(captured.url.toString(),
        'https://bkt.oss-cn-test.aliyuncs.com/todo/devices/dev-a/head.json');
    expect(captured.headers['Authorization'],
        contains('Credential=ak/20261209/cn-test/s3/aws4_request'));
    expect(captured.headers['x-amz-content-sha256'], isNotNull);
    expect(captured.headers['x-amz-date'], '20261209T000000Z');
  });

  test('path-style 列举设备, 带命名空间 XML 与续页', () async {
    final urls = <Uri>[];
    final backend = S3Backend(
      endpoint: Uri.parse('http://127.0.0.1:9000'),
      bucket: 'bkt',
      region: 'us-east-1',
      accessKey: 'ak',
      secretKey: 'sk',
      prefix: 'todo/',
      pathStyle: true,
      clock: () => DateTime.utc(2026, 12, 9),
      client: MockClient((req) async {
        urls.add(req.url);
        if (urls.length == 1) {
          return http.Response(
              '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
              '<IsTruncated>true</IsTruncated>'
              '<NextContinuationToken>tok123</NextContinuationToken>'
              '<CommonPrefixes><Prefix>todo/devices/dev-a/</Prefix></CommonPrefixes>'
              '</ListBucketResult>',
              200);
        }
        return http.Response(
            '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
            '<IsTruncated>false</IsTruncated>'
            '<CommonPrefixes><Prefix>todo/devices/dev-b/</Prefix></CommonPrefixes>'
            '</ListBucketResult>',
            200);
      }),
    );

    final ids = await backend.listDeviceIds();

    expect(ids, ['dev-a', 'dev-b']);
    expect(urls[0].path, '/bkt/');
    expect(urls[0].queryParameters['prefix'], 'todo/devices/');
    expect(urls[0].queryParameters['delimiter'], '/');
    expect(urls[1].queryParameters['continuation-token'], 'tok123');
  });

  test('GET 404 返回 null, DELETE 204/404 视为成功', () async {
    final backend = S3Backend(
      endpoint: Uri.parse('https://s3.example.com'),
      bucket: 'bkt',
      region: 'us-east-1',
      accessKey: 'ak',
      secretKey: 'sk',
      clock: () => DateTime.utc(2026, 12, 9),
      client: MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response('<Error><Code>NoSuchKey</Code></Error>', 404);
        }
        return http.Response('', 204);
      }),
    );

    expect(await backend.get('devices/x/head.json'), isNull);
    await backend.delete('devices/x/seg-000000000001.jsonl');
  });

  test('blob 二进制 PUT/GET 与 HEAD exists', () async {
    final bytes = Uint8List.fromList([0, 9, 255]);
    Uint8List? putBody;
    final methods = <String>[];
    final backend = S3Backend(
      endpoint: Uri.parse('https://s3.example.com'),
      bucket: 'bkt',
      region: 'us-east-1',
      accessKey: 'ak',
      secretKey: 'sk',
      clock: () => DateTime.utc(2026, 12, 9),
      client: MockClient((req) async {
        methods.add(req.method);
        if (req.method == 'PUT') {
          putBody = Uint8List.fromList(req.bodyBytes);
          return http.Response('', 200);
        }
        if (req.method == 'GET') {
          return http.Response.bytes(bytes, 200);
        }
        if (req.url.path.endsWith('missing')) {
          return http.Response('', 404);
        }
        return http.Response('', 200);
      }),
    );

    await backend.putBytes('blobs/h1', bytes);
    expect(putBody, bytes);
    expect(await backend.getBytes('blobs/h1'), bytes);
    expect(await backend.exists('blobs/h1'), isTrue);
    expect(await backend.exists('blobs/missing'), isFalse);
    expect(methods, contains('HEAD'));
  });

  test('listBlobs 按前缀列举 Contents 键并去掉前缀', () async {
    late Uri url;
    final backend = S3Backend(
      endpoint: Uri.parse('https://s3.example.com'),
      bucket: 'bkt',
      region: 'us-east-1',
      accessKey: 'ak',
      secretKey: 'sk',
      prefix: 'todo/',
      clock: () => DateTime.utc(2026, 12, 9),
      client: MockClient((req) async {
        url = req.url;
        return http.Response(
            '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
            '<IsTruncated>false</IsTruncated>'
            '<Contents><Key>todo/blobs/h1</Key></Contents>'
            '<Contents><Key>todo/blobs/h2</Key></Contents>'
            '<CommonPrefixes><Prefix>todo/blobs/sub/</Prefix></CommonPrefixes>'
            '</ListBucketResult>',
            200);
      }),
    );

    expect(await backend.listBlobs(), ['h1', 'h2']);
    expect(url.queryParameters['prefix'], 'todo/blobs/');
    expect(url.queryParameters['delimiter'], '/');
  });
}
