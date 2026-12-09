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
}
