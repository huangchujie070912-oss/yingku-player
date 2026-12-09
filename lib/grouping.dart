import 'filename_parser.dart';
import 'models.dart';

/// 影片分组整合：把平铺的单集文件归成「一部剧 / 一部电影」。
///
/// 规则（0.3.0）：
/// - 以父文件夹为剧集组：同一非根、非分类文件夹内多个视频 → 一部电视剧，
///   组名取文件夹名并清洗（去 1080p/x264/字幕组等噪音，保留年份）。
/// - 季文件夹（Season 1 / S01 / 第1季）归到上一级剧名下，季号记在集上；
///   文件夹名带「第X季 / Season X」后缀的同样剥离并合并同名剧。
/// - 根目录或分类文件夹（电影/电视剧/视频…）里的文件不按文件夹硬凑：
///   带集数标记（SxxExx / 第X集 / EP01 / 纯数字 01）且片名有意义的
///   按片名归成电视剧，其余各自成一部电影。
/// - 单文件在专属文件夹里：带集数标记 → 电视剧（1 集），否则电影。

enum MediaKind { movie, tv }

class MediaGroup {
  MediaGroup({
    required this.id,
    required this.title,
    required this.kind,
    required this.sourceId,
    this.year,
  });

  final String id;
  final String title;
  final MediaKind kind;
  final String sourceId;
  int? year;
  final List<MediaItem> items = [];

  String? posterUrl;
  String? overview;
  double? rating;

  bool get isTv => kind == MediaKind.tv;
  int get episodeCount => items.length;
  int get seasonCount =>
      items.map((e) => e.season ?? 1).toSet().length.clamp(1, 99);

  /// 海报卡副标题：电视剧「共 N 集 · 共 X 季」，电影年份。
  String get subtitle {
    if (isTv) {
      return seasonCount > 1
          ? '共 $seasonCount 季 · $episodeCount 集'
          : '共 $episodeCount 集';
    }
    return year != null ? '$year' : '电影';
  }
}

const _genericFolders = <String>{
  '电影',
  '电视剧',
  '剧集',
  '视频',
  '影片',
  '影视',
  '综艺',
  '动漫',
  '动画',
  '纪录片',
  '我的应用数据',
  'apps',
  'video',
  'videos',
  'movie',
  'movies',
  'tv',
  'shows',
  'download',
  'downloads',
  '下载',
};

String _normPath(String p) =>
    p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

String _baseName(String path) {
  final parts = _normPath(path).split('/').where((e) => e.isNotEmpty);
  return parts.isEmpty ? '' : parts.last;
}

String _parentPath(String path) {
  final norm = _normPath(path);
  final i = norm.lastIndexOf('/');
  return i <= 0 ? '' : norm.substring(0, i);
}

const _cnDigits = {
  '零': 0,
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
};

/// 解析中文数字（十以内组合，如 十二、二十三），失败返回 null。
int? parseChineseNumber(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(t)) return int.parse(t);
  if (t == '十') return 10;
  final ten = t.indexOf('十');
  if (ten >= 0) {
    final hi = ten == 0 ? 1 : _cnDigits[t.substring(0, ten)];
    final lo = ten == t.length - 1 ? 0 : _cnDigits[t.substring(ten + 1)];
    if (hi == null || lo == null) return null;
    return hi * 10 + lo;
  }
  return _cnDigits[t];
}

/// 从文件名识别集号：SxxExx/第X集已由 parseFileName 处理，
/// 这里补纯数字（01.mkv）、EP01、片名后跟集号（走马上任 01.mkv）。
int? detectEpisode(String fileName, ParsedName parsed) {
  if (parsed.episode != null) return parsed.episode;
  var stem = fileName;
  final dot = stem.lastIndexOf('.');
  if (dot > 0) stem = stem.substring(0, dot);
  final s = stem.trim();
  // 纯数字集数：01 / 1 / 001（4 位数多为年份，不算）
  final pure = RegExp(r'^0*(\d{1,3})$').firstMatch(s);
  if (pure != null) return int.parse(pure.group(1)!);
  // EP01 / E01（可独立或跟在片名后）
  final ep = RegExp(
    r'(?:^|[\s._\-])EP?\s?0*(\d{1,3})(?:$|[\s._\-])',
    caseSensitive: false,
  ).firstMatch(s);
  if (ep != null && RegExp(r'EP', caseSensitive: false).hasMatch(s)) {
    return int.parse(ep.group(1)!);
  }
  // 第十二集（中文数字）
  final cn = RegExp(r'第\s*([零一二两三四五六七八九十]+)\s*[集话期]').firstMatch(s);
  if (cn != null) return parseChineseNumber(cn.group(1)!);
  // 片名 + 分隔符 + 集号（可带规格噪音后缀）：走马上任.01.1080p
  final tail = RegExp(
    r'^(.+?)[\s._\-]+0*(\d{1,3})(?:[\s._\-]+(?:\d{3,4}p|4k|hd|web|bluray|x26[45]|h26[45]).*)?$',
    caseSensitive: false,
  ).firstMatch(s);
  if (tail != null) {
    final head = tail.group(1)!.trim();
    // 头部不能是纯数字/年份，避免把「2019 01」之类误判
    if (head.isNotEmpty && !RegExp(r'^\d+$').hasMatch(head)) {
      return int.parse(tail.group(2)!);
    }
  }
  return null;
}

/// 文件夹名清洗成组名（去噪音、保留年份）。parseFileName 按文件名
/// 逻辑会吃掉最后一个点后段，补 .mkv 让年份等信息正常解析。
({String title, int? year}) cleanFolderName(String folderName) {
  final c = cleanScrapeQuery(folderName);
  if (c.query.isNotEmpty) return (title: c.query, year: c.year);
  // 清洗后无片名（如文件夹就叫 4K.mkv）：显示保留原名去扩展名，不刮削
  final display = folderName
      .trim()
      .replaceAll(
        RegExp(
          r'\.(mkv|mp4|avi|mov|rmvb|wmv|flv|webm|ts|m4v|iso)$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  return (title: display.isEmpty ? folderName : display, year: null);
}

bool _isPureNumberTitle(String t) => RegExp(r'^\d+$').hasMatch(t.trim());

/// 季文件夹识别：Season 1 / S01 / 第1季 / 第一季。
int? _seasonFolderNumber(String base) {
  final s = base.trim();
  var m = RegExp(
    r'^(?:season|s)\s*0*(\d{1,2})$',
    caseSensitive: false,
  ).firstMatch(s);
  if (m != null) return int.parse(m.group(1)!);
  m = RegExp(r'^第\s*(\d{1,2}|[零一二两三四五六七八九十]+)\s*季$').firstMatch(s);
  if (m != null) return parseChineseNumber(m.group(1)!);
  return null;
}

/// 文件夹名带季后缀：神探狄仁杰第1季 / Show Season 2 / Show S02。
({String name, int? season}) _stripSeasonSuffix(String base) {
  var m = RegExp(r'^(.+?)[\s._\-]*第\s*(\d{1,2}|[零一二两三四五六七八九十]+)\s*季$')
      .firstMatch(base.trim());
  if (m != null) {
    return (name: m.group(1)!.trim(), season: parseChineseNumber(m.group(2)!));
  }
  m = RegExp(
    r'^(.+?)[\s._\-]+(?:season|s)\s*0*(\d{1,2})$',
    caseSensitive: false,
  ).firstMatch(base.trim());
  if (m != null) {
    return (name: m.group(1)!.trim(), season: int.parse(m.group(2)!));
  }
  return (name: base, season: null);
}

/// 自然排序比较：01 < 02 < 10，第2集 < 第10集。
int naturalCompare(String a, String b) {
  final re = RegExp(r'\d+|\D+');
  final pa = re.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final pb = re.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final na = int.tryParse(pa[i]);
    final nb = int.tryParse(pb[i]);
    final c = (na != null && nb != null)
        ? na.compareTo(nb)
        : pa[i].compareTo(pb[i]);
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

class _ItemInfo {
  _ItemInfo(this.item, this.episode, this.seasonFromFolder, this.effFolder);
  final MediaItem item;
  final int? episode;
  final int? seasonFromFolder;

  /// 生效分组文件夹（季文件夹已上提一级）；空串表示无文件夹信息。
  final String effFolder;
}

/// 把条目分组。rootFolders: sourceId -> 来源根目录路径（根目录里的
/// 文件不按文件夹凑组）。分组结果回填 item.groupTitle/episodeLabel。
List<MediaGroup> groupItems(
  List<MediaItem> items, {
  Map<String, String> rootFolders = const {},
}) {
  final roots = {
    for (final e in rootFolders.entries) e.key: _normPath(e.value),
  };

  final infos = <_ItemInfo>[];
  for (final item in items) {
    final parsed = parseFileName(
      item.fileName.isEmpty ? item.title : item.fileName,
    );
    final ep = detectEpisode(item.fileName, parsed);
    var folder = _normPath(item.folderPath);
    int? seasonFromFolder;
    final base = _baseName(folder);
    final seasonNum = _seasonFolderNumber(base);
    if (seasonNum != null && folder.isNotEmpty) {
      seasonFromFolder = seasonNum;
      folder = _parentPath(folder);
    }
    infos.add(_ItemInfo(item, ep, seasonFromFolder, folder));
  }

  final groups = <MediaGroup>[];
  final ungrouped = <_ItemInfo>[];

  // 1) 按生效文件夹分桶（非根、非分类文件夹）
  final buckets = <String, List<_ItemInfo>>{};
  for (final info in infos) {
    final folder = info.effFolder;
    final base = _baseName(folder);
    final isRoot = folder.isEmpty || folder == roots[info.item.sourceId];
    if (isRoot || _genericFolders.contains(base.toLowerCase())) {
      ungrouped.add(info);
    } else {
      buckets.putIfAbsent('${info.item.sourceId}|$folder', () => []).add(info);
    }
  }

  for (final bucket in buckets.values) {
    final folder = bucket.first.effFolder;
    final stripped = _stripSeasonSuffix(_baseName(folder));
    final cleaned = cleanFolderName(stripped.name);
    final folderTitle = cleaned.title;
    if (bucket.length >= 2) {
      final g = MediaGroup(
        id: 'tv:${bucket.first.item.sourceId}:$folder',
        title: folderTitle,
        kind: MediaKind.tv,
        sourceId: bucket.first.item.sourceId,
        year: cleaned.year,
      );
      for (final info in bucket) {
        _attach(g, info, stripped.season);
      }
      groups.add(g);
    } else {
      final info = bucket.single;
      if (info.episode != null) {
        // 专属文件夹里单集 → 电视剧（组名用文件夹名，如 英雄/01.mkv）
        final g = MediaGroup(
          id: 'tv:${info.item.sourceId}:$folder',
          title: folderTitle,
          kind: MediaKind.tv,
          sourceId: info.item.sourceId,
          year: cleaned.year ?? info.item.year,
        );
        _attach(g, info, stripped.season);
        groups.add(g);
      } else {
        // 单文件电影：片名用解析结果，年份可借文件夹名
        final title = _isPureNumberTitle(info.item.title)
            ? folderTitle
            : info.item.title;
        final g = MediaGroup(
          id: 'movie:${info.item.id}',
          title: title,
          kind: MediaKind.movie,
          sourceId: info.item.sourceId,
          year: info.item.year ?? cleaned.year,
        );
        _attach(g, info, null);
        groups.add(g);
      }
    }
  }

  // 2) 无文件夹组：带集数标记且片名有意义 → 按片名归剧；其余电影
  final tvByTitle = <String, MediaGroup>{};
  for (final info in ungrouped) {
    final item = info.item;
    if (info.episode != null && !_isPureNumberTitle(item.title)) {
      final key =
          '${item.sourceId}|${item.title.toLowerCase()}|${item.year ?? ''}';
      final g = tvByTitle.putIfAbsent(
        key,
        () => MediaGroup(
          id: 'tv:$key',
          title: item.title,
          kind: MediaKind.tv,
          sourceId: item.sourceId,
          year: item.year,
        ),
      );
      _attach(g, info, null);
    } else {
      final g = MediaGroup(
        id: 'movie:${item.id}',
        title: item.title,
        kind: MediaKind.movie,
        sourceId: item.sourceId,
        year: item.year,
      );
      _attach(g, info, null);
      groups.add(g);
    }
  }
  groups.addAll(tvByTitle.values);

  // 3) 合并同名电视剧（不同季文件夹/来源内同名剧），年份冲突不合并
  final merged = <MediaGroup>[];
  final tvIndex = <String, MediaGroup>{};
  for (final g in groups) {
    if (!g.isTv) {
      merged.add(g);
      continue;
    }
    final key = '${g.sourceId}|${g.title.toLowerCase()}';
    final exist = tvIndex[key];
    if (exist != null &&
        (exist.year == null || g.year == null || exist.year == g.year)) {
      exist.year ??= g.year;
      for (final item in g.items) {
        item.groupTitle = exist.title;
        exist.items.add(item);
      }
    } else {
      tvIndex[key] = g;
      merged.add(g);
    }
  }

  // 4) 组内排序 + 回填集号标签
  for (final g in merged) {
    g.items.sort((a, b) {
      final sa = a.season ?? 1;
      final sb = b.season ?? 1;
      if (sa != sb) return sa.compareTo(sb);
      final ea = a.episode;
      final eb = b.episode;
      if (ea != null && eb != null && ea != eb) return ea.compareTo(eb);
      if (ea != null && eb == null) return -1;
      if (ea == null && eb != null) return 1;
      return naturalCompare(a.fileName, b.fileName);
    });
    if (g.isTv) {
      for (final item in g.items) {
        item.episodeLabel = _episodeLabel(item, g.seasonCount);
      }
    }
  }

  merged.sort((a, b) => naturalCompare(a.title, b.title));
  return merged;
}

void _attach(MediaGroup g, _ItemInfo info, int? seasonFromName) {
  final item = info.item;
  item.groupTitle = g.title;
  item.episode ??= info.episode;
  item.season ??= info.seasonFromFolder ?? seasonFromName;
  g.items.add(item);
}

String _episodeLabel(MediaItem item, int seasonCount) {
  final ep = item.episode;
  if (ep == null) return item.fileName;
  final season = item.season ?? 1;
  if (seasonCount > 1 || season > 1) return '第 $season 季第 $ep 集';
  return '第 $ep 集';
}
