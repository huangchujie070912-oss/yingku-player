import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yingku/filename_parser.dart';
import 'package:yingku/models.dart';
import 'package:yingku/scanner.dart';
import 'package:yingku/store.dart';

void main() {
  group('parseFileName', () {
    test('英文片名带年份与规格噪音', () {
      final p = parseFileName('The.Matrix.1999.1080p.BluRay.x264.mkv');
      expect(p.title, 'The Matrix');
      expect(p.year, 1999);
    });

    test('中文片名带括号年份', () {
      final p = parseFileName('流浪地球 (2019) 4K HDR.mp4');
      expect(p.title, '流浪地球');
      expect(p.year, 2019);
    });

    test('剧集 S01E02', () {
      final p = parseFileName('Breaking.Bad.S01E02.720p.WEB-DL.mkv');
      expect(p.title, 'Breaking Bad');
      expect(p.season, 1);
      expect(p.episode, 2);
    });

    test('中文集数', () {
      final p = parseFileName('三体 第05集 1080p.mp4');
      expect(p.title, '三体');
      expect(p.episode, 5);
    });

    test('字幕组前缀', () {
      final p = parseFileName('[字幕组] 你的名字 2016 [1080p].mkv');
      expect(p.title, '你的名字');
      expect(p.year, 2016);
    });
  });

  group('Store', () {
    test('进度与来源 JSON 往返', () async {
      final dir = await Directory.systemTemp.createTemp('yingku_test');
      final file = File('${dir.path}/store.json');
      final store = Store(file);
      store.sources.add(
        MediaSource(
          id: '1',
          type: SourceType.webdav,
          name: 'NAS',
          location: 'https://example.com/dav/',
          username: 'u',
          password: 'p',
        ),
      );
      store.upsertProgress(
        PlayProgress(
          mediaId: 'm1',
          positionMs: 60000,
          durationMs: 3600000,
          updatedAtMs: 1000,
          title: '测试片',
          playUri: '/tmp/a.mkv',
        ),
      );
      store.tmdbApiKey = 'test-key';
      await store.save();

      final loaded = Store(file);
      await loaded.load();
      expect(loaded.sources.single.type, SourceType.webdav);
      expect(loaded.sources.single.username, 'u');
      expect(loaded.progress['m1']?.positionMs, 60000);
      expect(loaded.tmdbApiKey, 'test-key');
      expect(loaded.recentProgress().single.title, '测试片');
      await dir.delete(recursive: true);
    });

    test('看完的进度不进继续观看', () {
      final store = Store(File('/tmp/nonexistent_yingku.json'));
      store.upsertProgress(
        PlayProgress(
          mediaId: 'done',
          positionMs: 3590000,
          durationMs: 3600000,
          updatedAtMs: 2,
          title: '看完的',
          playUri: '/tmp/b.mkv',
        ),
      );
      expect(store.recentProgress(), isEmpty);
    });
  });

  group('scanLocalFolder', () {
    test('递归扫描并匹配同名字幕', () async {
      final dir = await Directory.systemTemp.createTemp('yingku_scan');
      final sub = Directory('${dir.path}/movies');
      await sub.create();
      await File('${sub.path}/The.Matrix.1999.1080p.mkv').writeAsBytes([0]);
      await File('${sub.path}/The.Matrix.1999.1080p.zh.srt').writeAsString('x');
      await File('${sub.path}/readme.txt').writeAsString('x');
      final items = await scanLocalFolder(
        MediaSource(
          id: 's1',
          type: SourceType.local,
          name: 'movies',
          location: dir.path,
        ),
      );
      expect(items.length, 1);
      expect(items.single.title, 'The Matrix');
      expect(items.single.year, 1999);
      expect(items.single.subtitleUri, endsWith('.srt'));
      await dir.delete(recursive: true);
    });
  });
}
