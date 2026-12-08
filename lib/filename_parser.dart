/// 文件名解析：从 "The.Matrix.1999.1080p.BluRay.x264.mkv" 提取片名与年份。
class ParsedName {
  const ParsedName({required this.title, this.year, this.season, this.episode});
  final String title;
  final int? year;
  final int? season;
  final int? episode;
}

const _noise = <String>{
  '1080p',
  '720p',
  '480p',
  '2160p',
  '4k',
  '8k',
  'uhd',
  'fhd',
  'hd',
  'sd',
  'bluray',
  'blu-ray',
  'bdrip',
  'brrip',
  'webrip',
  'web-dl',
  'webdl',
  'hdtv',
  'dvdrip',
  'hdrip',
  'remux',
  'x264',
  'x265',
  'h264',
  'h265',
  'hevc',
  'avc',
  '10bit',
  'hdr',
  'hdr10',
  'dv',
  'dovi',
  'aac',
  'ac3',
  'dts',
  'atmos',
  'truehd',
  'flac',
  'mp3',
  'chs',
  'cht',
  'eng',
  'sub',
  'subs',
  'subtitle',
  'proper',
  'repack',
  'extended',
  'uncut',
  'theatrical',
  'directors',
  'cut',
  'complete',
  'internal',
  'limited',
  'multi',
  'dual',
  'audio',
  'yify',
  'yts',
  'rarbg',
  'galaxyrg',
  'fgt',
  'evo',
  'sparks',
  'geckos',
  'amzn',
  'nf',
  'hmax',
  'dsnp',
  'atvp',
  '国语',
  '中字',
  '双字',
  '字幕',
  '高清',
  '蓝光',
  '原盘',
  '修复版',
  '导演剪辑版',
  '加长版',
  '未删减',
};

ParsedName parseFileName(String fileName) {
  var name = fileName;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  // 去掉 [组名] (信息) 等括号内容，但保留年份括号先提取
  int? year;
  final yearInParen = RegExp(r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]')
      .firstMatch(name);
  if (yearInParen != null) year = int.parse(yearInParen.group(1)!);
  name = name.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
  name = name.replaceAll(RegExp(r']*】'), ' ');
  name = name.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  name = name.replaceAll(RegExp(r'[._]+'), ' ');
  name = name.replaceAll('-', ' ');

  int? season;
  int? episode;
  final se = RegExp(
    r'\bS(\d{1,2})E(\d{1,3})\b',
    caseSensitive: false,
  ).firstMatch(name);
  if (se != null) {
    season = int.parse(se.group(1)!);
    episode = int.parse(se.group(2)!);
    name = name.substring(0, se.start);
  } else {
    final cn = RegExp(r'第\s*(\d{1,3})\s*[集话期]').firstMatch(name);
    if (cn != null) {
      episode = int.parse(cn.group(1)!);
      name = name.substring(0, cn.start);
    }
  }

  final tokens = name.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  final kept = <String>[];
  for (final t in tokens) {
    final lower = t.toLowerCase();
    if (year == null && RegExp(r'^(19|20)\d{2}$').hasMatch(t)) {
      year = int.parse(t);
      break; // 年份之后通常全是规格噪音
    }
    if (_noise.contains(lower)) {
      if (kept.isNotEmpty) break;
      continue;
    }
    if (RegExp(r'^\d{3,4}p$', caseSensitive: false).hasMatch(t)) break;
    kept.add(t);
  }
  var title = kept.join(' ').trim();
  if (title.isEmpty) title = fileName;
  return ParsedName(title: title, year: year, season: season, episode: episode);
}
