import 'package:flutter_test/flutter_test.dart';
import 'package:todo/sync/s3_signer.dart';

void main() {
  test('AWS 官方文档 GET Object 示例向量', () {
    final signer = SigV4Signer(
      accessKey: 'AKIAIOSFODNN7EXAMPLE',
      secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
      region: 'us-east-1',
    );

    final headers = signer.signedHeaders(
      method: 'GET',
      url: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
      body: const [],
      nowUtc: DateTime.utc(2013, 5, 24),
      extraHeaders: {'Range': 'bytes=0-9'},
    );

    expect(headers['x-amz-date'], '20130524T000000Z');
    expect(headers['x-amz-content-sha256'],
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    expect(
        headers['Authorization'],
        'AWS4-HMAC-SHA256 '
        'Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
        'SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, '
        'Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41');
  });

  test('查询参数按 key 排序并 RFC3986 编码', () {
    expect(SigV4Signer.uriEncode('a b/c~'), 'a%20b%2Fc~');
    final signer = SigV4Signer(
        accessKey: 'ak', secretKey: 'sk', region: 'cn-test');
    final headers = signer.signedHeaders(
      method: 'GET',
      url: Uri.parse(
          'https://bkt.oss.example.com/?prefix=todo%2Fdevices%2F&list-type=2&delimiter=%2F'),
      body: const [],
      nowUtc: DateTime.utc(2026, 12, 9),
    );
    expect(headers['Authorization'], contains('SignedHeaders=host;x-amz-content-sha256;x-amz-date'));
  });
}
