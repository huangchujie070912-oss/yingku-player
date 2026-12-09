import 'package:flutter_test/flutter_test.dart';
import 'package:yingku/filename_parser.dart';
import 'package:yingku/grouping.dart';
import 'package:yingku/models.dart';

MediaItem item(
  String fileName, {
  String folder = '/apps/yingku',
  String sourceId = 'bd',
}) {
  final parsed = parseFileName(fileName);
  return MediaItem(
    id: '$sourceId:$folder/$fileName',
    sourceId: sourceId,
    title: parsed.title,
    year: parsed.year,
    season: parsed.season,
    episode: parsed.episode,
    fileName: fileName,
    playUri: 'baidu://1',
    isRemote: true,
    folderPath: folder,
  );
}

const roots = {'bd': '/apps/yingku'};

void main() {
  group('detectEpisode', () {
    test('纯数字集数 01', () {
      expect(detectEpisode('01.mkv', parseFileName('01.mkv')), 1);
      expect(detectEpisode('10.mp4', parseFileName('10.mp4')), 10);
    });
    test('EP01 与片名后集号', () {
      expect(detectEpisode('走马上任 EP03.mkv', parseFileName('x.mkv')), 3);
      expect(detectEpisode('走马上任.07.1080p.mkv', parseFileName('x.mkv')), 7);
    });
    test('中文数字集数', () {
      expect(detectEpisode('三体 第十二集.mp4', parseFileName('x.mp4')), 12);
    });
    test('年份与片名尾数不误判', () {
      expect(detectEpisode('英雄 2002.mkv', parseFileName('英雄 2002.mkv')), null);
      expect(detectEpisode('流浪地球2.mkv', parseFileName('流浪地球2.mkv')), null);
    });
  });

  group('groupItems 文件夹整合', () {
    test('剧集文件夹 01/02 平铺归成一部剧，集号自然排序', () {
      final groups = groupItems([
        item('10.mkv', folder: '/apps/yingku/走马上任'),
        item('02.mkv', folder: '/apps/yingku/走马上任'),
        item('01.mkv', folder: '/apps/yingku/走马上任'),
      ], rootFolders: roots);
      expect(groups.length, 1);
      final g = groups.single;
      expect(g.isTv, isTrue);
      expect(g.title, '走马上任');
      expect(g.episodeCount, 3);
      expect(g.items.map((e) => e.episode).toList(), [1, 2, 10]);
      expect(g.items.first.displayTitle, '走马上任 第 1 集');
      expect(g.subtitle, '共 3 集');
    });

    test('文件夹名噪音清洗保留年份', () {
      final groups = groupItems([
        item('01.mkv', folder: '/apps/yingku/神探狄仁杰.2024.1080p.WEB-DL'),
        item('02.mkv', folder: '/apps/yingku/神探狄仁杰.2024.1080p.WEB-DL'),
      ], rootFolders: roots);
      expect(groups.single.title, '神探狄仁杰');
      expect(groups.single.year, 2024);
    });

    test('季文件夹归到剧名下并合并多季', () {
      final groups = groupItems([
        item('01.mkv', folder: '/apps/yingku/神探狄仁杰/第1季'),
        item('02.mkv', folder: '/apps/yingku/神探狄仁杰/第1季'),
        item('01.mkv', folder: '/apps/yingku/神探狄仁杰/Season 2'),
      ], rootFolders: roots);
      expect(groups.length, 1);
      final g = groups.single;
      expect(g.title, '神探狄仁杰');
      expect(g.seasonCount, 2);
      expect(g.subtitle, '共 2 季 · 3 集');
      expect(g.items.last.episodeLabel, '第 2 季第 1 集');
    });

    test('文件夹名带季后缀合并同名剧', () {
      final groups = groupItems([
        item('01.mkv', folder: '/apps/yingku/燕双鹰系列第1季'),
        item('01.mkv', folder: '/apps/yingku/燕双鹰系列第2季'),
      ], rootFolders: roots);
      expect(groups.length, 1);
      expect(groups.single.title, '燕双鹰系列');
      expect(groups.single.seasonCount, 2);
    });

    test('单文件电影各自成组', () {
      final groups = groupItems([
        item('英雄.2002.1080p.mkv', folder: '/apps/yingku/英雄'),
        item('Interstellar.2014.BluRay.mkv', folder: '/apps/yingku'),
      ], rootFolders: roots);
      expect(groups.length, 2);
      expect(groups.every((g) => !g.isTv), isTrue);
      expect(groups.map((g) => g.title), containsAll(['英雄', 'Interstellar']));
    });

    test('根目录 SxxExx 按片名归剧，电影不被凑组', () {
      final groups = groupItems([
        item('Breaking.Bad.S01E02.mkv'),
        item('Breaking.Bad.S01E01.mkv'),
        item('Inception.2010.mkv'),
        item('Avatar.2009.mkv'),
      ], rootFolders: roots);
      expect(groups.length, 3);
      final tv = groups.firstWhere((g) => g.isTv);
      expect(tv.title, 'Breaking Bad');
      expect(tv.items.map((e) => e.episode).toList(), [1, 2]);
    });

    test('分类文件夹里的文件不硬凑成一部剧', () {
      final groups = groupItems([
        item('英雄.2002.mkv', folder: '/apps/yingku/电影'),
        item('平原烽火.2019.mkv', folder: '/apps/yingku/电影'),
        item('走马上任 第01集.mkv', folder: '/apps/yingku/电视剧'),
        item('走马上任 第02集.mkv', folder: '/apps/yingku/电视剧'),
      ], rootFolders: roots);
      expect(groups.length, 3);
      expect(groups.where((g) => g.isTv).length, 1);
      expect(groups.firstWhere((g) => g.isTv).title, '走马上任');
    });

    test('本地路径同样适用（反斜杠）', () {
      final groups = groupItems(
        [
          item('01.mkv', folder: r'D:\影片\隋唐英雄', sourceId: 'local'),
          item('02.mkv', folder: r'D:\影片\隋唐英雄', sourceId: 'local'),
        ],
        rootFolders: const {'local': r'D:\影片'},
      );
      expect(groups.single.title, '隋唐英雄');
      expect(groups.single.episodeCount, 2);
    });
  });

  group('naturalCompare', () {
    test('数字段按数值比', () {
      final list = ['第10集', '第2集', '第1集']..sort(naturalCompare);
      expect(list, ['第1集', '第2集', '第10集']);
    });
  });

  group('cleanFolderName', () {
    test('去规格噪音', () {
      final c = cleanFolderName('显微镜下的大明之丝绢案.2023.2160p.WEB-DL.x265');
      expect(c.title, '显微镜下的大明之丝绢案');
      expect(c.year, 2023);
    });
  });
}
