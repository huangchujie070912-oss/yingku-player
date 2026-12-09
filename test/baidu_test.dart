import 'package:flutter_test/flutter_test.dart';
import 'package:yingku/baidu.dart';
import 'package:yingku/models.dart';

void main() {
  group('百度授权 URL 拼接', () {
    test('授权页面 URL', () {
      final uri = baiduAuthorizeUri('myappkey');
      expect(uri.scheme, 'https');
      expect(uri.host, 'openapi.baidu.com');
      expect(uri.path, '/oauth/2.0/authorize');
      expect(uri.queryParameters['response_type'], 'code');
      expect(uri.queryParameters['client_id'], 'myappkey');
      expect(uri.queryParameters['redirect_uri'], 'oob');
      expect(uri.queryParameters['scope'], 'basic,netdisk');
      expect(uri.queryParameters['qrcode'], '1');
    });

    test('授权码换 token 请求', () {
      final uri = baiduTokenUri(
        code: ' code123 ',
        appKey: 'ak',
        secretKey: 'sk',
      );
      expect(uri.path, '/oauth/2.0/token');
      expect(uri.queryParameters['grant_type'], 'authorization_code');
      expect(uri.queryParameters['code'], 'code123');
      expect(uri.queryParameters['client_id'], 'ak');
      expect(uri.queryParameters['client_secret'], 'sk');
      expect(uri.queryParameters['redirect_uri'], 'oob');
    });

    test('刷新 token 请求', () {
      final uri = baiduRefreshUri(
        refreshToken: 'rt-1',
        appKey: 'ak',
        secretKey: 'sk',
      );
      expect(uri.queryParameters['grant_type'], 'refresh_token');
      expect(uri.queryParameters['refresh_token'], 'rt-1');
      expect(uri.queryParameters['client_id'], 'ak');
      expect(uri.queryParameters['client_secret'], 'sk');
    });
  });

  group('百度响应解析（假数据）', () {
    test('token 响应', () {
      final t = parseBaiduToken({
        'access_token': 'at-1',
        'refresh_token': 'rt-1',
        'expires_in': 2592000,
        'scope': 'basic netdisk',
      });
      expect(t.accessToken, 'at-1');
      expect(t.refreshToken, 'rt-1');
      expect(t.expiresInSeconds, 2592000);
    });

    test('token 错误响应抛中文提示', () {
      expect(
        () => parseBaiduToken({
          'error': 'invalid_grant',
          'error_description': 'code expired',
        }),
        throwsA(
          isA<BaiduException>().having(
            (e) => e.message,
            'message',
            contains('授权码'),
          ),
        ),
      );
    });

    test('errno 中文映射与未知码原样显示', () {
      expect(baiduErrnoMessage(-6, null), contains('身份验证失败'));
      expect(baiduErrnoMessage(111, null), contains('过期'));
      expect(baiduErrnoMessage(31034, null), contains('频繁'));
      expect(baiduErrnoMessage(99999, 'weird'), contains('99999'));
      expect(baiduErrnoMessage(99999, 'weird'), contains('weird'));
    });

    test('listall 解析 + 视频筛选 + 外挂字幕匹配', () {
      final page = parseBaiduListAll({
        'errno': 0,
        'has_more': 0,
        'list': [
          {
            'fs_id': 1001,
            'path': '/apps/yingku/电影/The.Matrix.1999.1080p.mkv',
            'server_filename': 'The.Matrix.1999.1080p.mkv',
            'isdir': 0,
            'size': 123456,
          },
          {
            'fs_id': 1002,
            'path': '/apps/yingku/电影/The.Matrix.1999.1080p.zh.srt',
            'server_filename': 'The.Matrix.1999.1080p.zh.srt',
            'isdir': 0,
            'size': 100,
          },
          {
            'fs_id': 1003,
            'path': '/apps/yingku/电影',
            'server_filename': '电影',
            'isdir': 1,
            'size': 0,
          },
          {
            'fs_id': 1004,
            'path': '/apps/yingku/readme.txt',
            'server_filename': 'readme.txt',
            'isdir': 0,
            'size': 10,
          },
        ],
      });
      expect(page.hasMore, isFalse);
      expect(page.entries.length, 4);

      final source = MediaSource(
        id: 'b1',
        type: SourceType.baidu,
        name: '百度网盘',
        location: '/apps/yingku',
        appName: 'yingku',
      );
      final items = baiduEntriesToItems(source, page.entries);
      expect(items.length, 1);
      expect(items.single.title, 'The Matrix');
      expect(items.single.year, 1999);
      expect(items.single.playUri, 'baidu://1001');
      expect(items.single.subtitleUri, 'baidu://1002');
      expect(items.single.isRemote, isTrue);
    });

    test('listall errno 非 0 抛错，111 标记需重新授权', () {
      expect(
        () => parseBaiduListAll({'errno': 111, 'errmsg': 'token expired'}),
        throwsA(
          isA<BaiduException>().having((e) => e.needReauth, 'needReauth', true),
        ),
      );
    });

    test('filemetas dlink 解析并拼 access_token', () {
      final dlink = parseBaiduDlink({
        'errno': 0,
        'list': [
          {'fs_id': 1001, 'dlink': 'https://d.pcs.baidu.com/file/abc?x=1'},
        ],
      }, 'at-1');
      expect(dlink, 'https://d.pcs.baidu.com/file/abc?x=1&access_token=at-1');

      final dlink2 = parseBaiduDlink({
        'errno': 0,
        'list': [
          {'fs_id': 1001, 'dlink': 'https://d.pcs.baidu.com/file/abc'},
        ],
      }, 'at-1');
      expect(dlink2, 'https://d.pcs.baidu.com/file/abc?access_token=at-1');
    });
  });

  group('百度 HTTP 400 诊断与专属目录', () {
    test('非 2xx body 含 errno/errmsg 拼进提示', () {
      final e = baiduHttpError(400, '{"errno":-9,"errmsg":"file not exist"}');
      expect(e, isNotNull);
      expect(e!.errno, -9);
      expect(e.message, contains('不存在'));
      expect(e.message, contains('HTTP 400'));
      expect(e.message, isNot(contains('access_token')));
    });

    test('非 2xx OAuth error body 交回调用方', () {
      expect(
        baiduHttpError(
          400,
          '{"error":"invalid_grant","error_description":"x"}',
        ),
        isNull,
      );
    });

    test('非 2xx 无可解析 body 只报 HTTP 码', () {
      final e = baiduHttpError(400, '<html>Bad Request</html>');
      expect(e!.message, contains('HTTP 400'));
      expect(e.errno, isNull);
    });

    test('目录不存在 errno 映射', () {
      expect(baiduDirMissingErrnos, containsAll(<int>[-7, -9, 31066]));
      expect(baiduErrnoMessage(-9, null), contains('不存在'));
      expect(
        () => parseBaiduListAll({'errno': -9, 'errmsg': 'not exist'}),
        throwsA(isA<BaiduException>().having((e) => e.errno, 'errno', -9)),
      );
    });

    test('listall 请求带 web=1', () {
      final uri = baiduListAllUri(
        accessToken: 'at',
        path: '/apps/yingku',
        start: 0,
        limit: 1000,
      );
      expect(uri.queryParameters['method'], 'listall');
      expect(uri.queryParameters['web'], '1');
      expect(uri.queryParameters['recursion'], '1');
      expect(uri.queryParameters['path'], '/apps/yingku');
    });

    test('建目录请求构造', () {
      final uri = baiduCreateDirUri('at');
      expect(uri.path, '/rest/2.0/xpan/file');
      expect(uri.queryParameters['method'], 'create');
      final body = baiduCreateDirBody('/apps/yingku');
      expect(body['path'], '/apps/yingku');
      expect(body['isdir'], '1');
      expect(body['rtype'], '0');
      expect(baiduAlreadyExistsErrnos, contains(-8));
    });
  });
}
