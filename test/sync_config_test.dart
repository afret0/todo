import 'package:flutter_test/flutter_test.dart';
import 'package:todo/state/sync_config.dart';

void main() {
  test('WebDAV 根目录自动补 /todo/', () {
    expect(normalizeWebdavUrl('https://dav.example.com'),
        'https://dav.example.com/todo/');
    expect(normalizeWebdavUrl('https://dav.example.com/'),
        'https://dav.example.com/todo/');
    expect(normalizeWebdavUrl('https://dav.example.com///'),
        'https://dav.example.com/todo/');
  });

  test('WebDAV 已有子目录保持不变', () {
    expect(normalizeWebdavUrl('https://dav.example.com/dav/todo/'),
        'https://dav.example.com/dav/todo/');
    expect(normalizeWebdavUrl('https://dav.example.com/other'),
        'https://dav.example.com/other');
  });

  test('坚果云 /dav/ 服务根自动补 todo/', () {
    expect(normalizeWebdavUrl('https://dav.jianguoyun.com/dav/'),
        'https://dav.jianguoyun.com/dav/todo/');
    expect(normalizeWebdavUrl('https://dav.jianguoyun.com/dav'),
        'https://dav.jianguoyun.com/dav/todo/');
  });

  test('坚果云已有子目录与其它主机 /dav/ 保持不变', () {
    expect(normalizeWebdavUrl('https://dav.jianguoyun.com/dav/todo/'),
        'https://dav.jianguoyun.com/dav/todo/');
    expect(normalizeWebdavUrl('https://dav.jianguoyun.com/dav/other/'),
        'https://dav.jianguoyun.com/dav/other/');
    expect(normalizeWebdavUrl('https://dav.example.com/dav/'),
        'https://dav.example.com/dav/');
  });

  test('WebDAV 空串与非法串原样返回', () {
    expect(normalizeWebdavUrl(''), '');
    expect(normalizeWebdavUrl('   '), '');
    expect(normalizeWebdavUrl('not-a-url'), 'not-a-url');
  });

  test('S3 空前缀或纯斜杠回退 todo/', () {
    expect(normalizeS3Prefix(''), 'todo/');
    expect(normalizeS3Prefix('   '), 'todo/');
    expect(normalizeS3Prefix('/'), 'todo/');
    expect(normalizeS3Prefix('///'), 'todo/');
  });

  test('S3 已有前缀保持不变', () {
    expect(normalizeS3Prefix('todo/'), 'todo/');
    expect(normalizeS3Prefix('mine/data'), 'mine/data');
  });

  test('normalizeSyncConfig 同时处理两后端', () {
    final c = normalizeSyncConfig(const SyncConfig(
        backend: 'webdav',
        webdavUrl: 'https://dav.example.com',
        s3Prefix: ''));
    expect(c.webdavUrl, 'https://dav.example.com/todo/');
    expect(c.s3Prefix, 'todo/');
  });

  test('远端丢失保护缺省开, 旧配置无字段视为开, JSON 往返保留关', () {
    const c = SyncConfig(backend: 'webdav');
    expect(c.lossProtect, isTrue);
    final legacy = SyncConfig.fromJson({'backend': 'webdav'});
    expect(legacy.lossProtect, isTrue);
    const off = SyncConfig(backend: 's3', lossProtect: false);
    final round = SyncConfig.fromJson(off.toJson());
    expect(round.lossProtect, isFalse);
  });
}