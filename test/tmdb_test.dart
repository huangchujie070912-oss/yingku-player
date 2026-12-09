import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yingku/filename_parser.dart';
import 'package:yingku/grouping.dart';
import 'package:yingku/store.dart';
import 'package:yingku/tmdb.dart';

void main() {
  group('cleanScrapeQuery 真实脏组名', () {
    test('序号 + 残缺【年份', () {
      expect(cleanScrapeQuery('1 英雄【2001'), (query: '英雄', year: 2001));
      expect(cleanScrapeQuery('3 飞虎神鹰【2011'), (query: '飞虎神鹰', year: 2011));
      expect(cleanScrapeQuery('5 大M枪神【2014'), (query: '大M枪神', year: 2014));
      expect(cleanScrapeQuery('4 孤D飞Y【2012'), (query: '孤D飞Y', year: 2012));
    });
    test('混排片名内数字不当年份，括号年份优先', () {
      expect(cleanScrapeQuery('2 猎ying1949 【2009'), (
        query: '猎ying1949',
        year: 2009,
      ));
    });
    test('只有规格的文件夹名清洗后为空（跳过刮削）', () {
      expect(cleanScrapeQuery('4K.mkv'), (query: '', year: null));
      expect(cleanScrapeQuery('1080p'), (query: '', year: null));
    });
    test('常规名与独立年份', () {
      expect(cleanScrapeQuery('显微镜下的大明之丝绢案.2023.2160p.WEB-DL'), (
        query: '显微镜下的大明之丝绢案',
        year: 2023,
      ));
      expect(cleanScrapeQuery('走马上任'), (query: '走马上任', year: null));
      expect(cleanScrapeQuery('Interstellar 2014 1080p'), (
        query: 'Interstellar',
        year: 2014,
      ));
    });
    test('组名显示清洗', () {
      expect(cleanFolderName('1 英雄【2001'), (title: '英雄', year: 2001));
      expect(cleanFolderName('4K.mkv').title, '4K');
    });
    test('纯中文兜底词', () {
      expect(cjkOnlyQuery('大M枪神'), '大枪神');
      expect(cjkOnlyQuery('猎ying1949'), '');
      expect(cjkOnlyQuery('飞虎神鹰'), '');
    });
  });

  group('镜像域名归一化', () {
    test('裸域名/带 scheme/带端口/留空', () {
      expect(
        TmdbScraper.normalizeHost('', 'api.themoviedb.org'),
        'https://api.themoviedb.org',
      );
      expect(
        TmdbScraper.normalizeHost('mirror.example.com', 'x'),
        'https://mirror.example.com',
      );
      expect(
        TmdbScraper.normalizeHost('https://mirror.example.com/', 'x'),
        'https://mirror.example.com',
      );
      expect(
        TmdbScraper.normalizeHost('mirror.example.com:8443', 'x'),
        'https://mirror.example.com:8443',
      );
    });
  });

  group('刮削与诊断（假 HTTP，不联网）', () {
    late Directory tmp;
    late Store store;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yingku_tmdb_test');
      store = Store(File('${tmp.path}/store.json'));
      store.tmdbApiKey = 'test-key-not-real';
    });
    tearDown(() async => tmp.delete(recursive: true));

    MediaGroup group(String title, {int? year}) => MediaGroup(
      id: 'tv:1',
      title: title,
      kind: MediaKind.tv,
      sourceId: 'bd',
      year: year,
    );

    test('搜索词清洗后请求，年份作 first_air_date_year，海报用图片镜像拼', () async {
      store.tmdbImageHost = 'img.mirror.example';
      Uri? seen;
      final client = MockClient((req) async {
        seen = req.url;
        return http.Response(
          jsonEncode({
            'results': [
              {'poster_path': '/p.jpg', 'overview': '简介', 'vote_average': 8.5},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final g = group('1 英雄【2001');
      final r = await TmdbScraper(store, client: client).enrichGroup(g);
      expect(r.error, isNull);
      expect(seen!.queryParameters['query'], '英雄');
      expect(seen!.queryParameters['first_air_date_year'], '2001');
      expect(g.posterUrl, 'https://img.mirror.example/t/p/w500/p.jpg');
      expect(g.rating, 8.5);
    });

    test('401 报告 Key 无效且不缓存未命中', () async {
      final client = MockClient((_) async => http.Response('{}', 401));
      final r = await TmdbScraper(
        store,
        client: client,
      ).enrichGroup(group('飞虎神鹰', year: 2011));
      expect(r.error, contains('Key 无效'));
      expect(store.scrapeCache, isEmpty);
    });

    test('网络异常报告连不上并提示镜像', () async {
      final client = MockClient((_) async {
        throw const SocketException('no route');
      });
      final r = await TmdbScraper(
        store,
        client: client,
      ).enrichGroup(group('飞虎神鹰'));
      expect(r.error, contains('连不上'));
      expect(r.error, contains('镜像'));
    });

    test('无片名组跳过不请求不报错', () async {
      var called = false;
      final client = MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      });
      final r = await TmdbScraper(
        store,
        client: client,
      ).enrichGroup(group('4K.mkv'));
      expect(r.error, isNull);
      expect(r.requested, isFalse);
      expect(called, isFalse);
    });

    test('未命中缓存可被 clearMissCache 清掉重试', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({'results': []}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      final scraper = TmdbScraper(store, client: client);
      await scraper.enrichGroup(group('不存在的剧'));
      expect(store.scrapeCache.length, 1);
      expect(TmdbScraper.clearMissCache(store), 1);
      expect(store.scrapeCache, isEmpty);
    });

    test('测试连接：成功/401 分类', () async {
      final ok = MockClient((_) async => http.Response('{}', 200));
      expect(
        await TmdbScraper(store, client: ok).testConnection(),
        contains('连接成功'),
      );
      final bad = MockClient((_) async => http.Response('{}', 401));
      expect(
        await TmdbScraper(store, client: bad).testConnection(),
        contains('Key 无效'),
      );
    });
  });
}
