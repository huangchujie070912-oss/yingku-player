import 'dart:io';

import 'filename_parser.dart';
import 'models.dart';

const videoExtensions = {
  '.mkv',
  '.mp4',
  '.avi',
  '.mov',
  '.rmvb',
  '.wmv',
  '.flv',
  '.webm',
  '.iso',
  '.ts',
  '.m4v',
  '.mpg',
  '.mpeg',
  '.3gp',
  '.m2ts',
};
const subtitleExtensions = {'.srt', '.ass', '.ssa', '.vtt', '.sub'};

String _ext(String path) {
  final i = path.lastIndexOf('.');
  return i < 0 ? '' : path.substring(i).toLowerCase();
}

String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

String _stem(String fileName) {
  final i = fileName.lastIndexOf('.');
  return i < 0 ? fileName : fileName.substring(0, i);
}

/// 递归扫描本地文件夹，返回视频列表并自动匹配同目录同名字幕。
Future<List<MediaItem>> scanLocalFolder(MediaSource source) async {
  final dir = Directory(source.location);
  if (!await dir.exists()) return [];
  final videos = <File>[];
  final subtitles = <String, String>{}; // 目录|主名小写 -> 字幕路径
  await for (final entity in dir.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final ext = _ext(entity.path);
    if (videoExtensions.contains(ext)) {
      videos.add(entity);
    } else if (subtitleExtensions.contains(ext)) {
      final key =
          '${entity.parent.path}|${_stem(_baseName(entity.path)).toLowerCase()}';
      subtitles[key] = entity.path;
      // 支持 movie.zh.srt / movie.chi.ass 这类带语言后缀的字幕
      final stem = _stem(_baseName(entity.path));
      final dot = stem.lastIndexOf('.');
      if (dot > 0) {
        final key2 =
            '${entity.parent.path}|${stem.substring(0, dot).toLowerCase()}';
        subtitles.putIfAbsent(key2, () => entity.path);
      }
    }
  }
  videos.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
  return videos.map((f) {
    final fileName = _baseName(f.path);
    final parsed = parseFileName(fileName);
    final subKey = '${f.parent.path}|${_stem(fileName).toLowerCase()}';
    return MediaItem(
      id: '${source.id}:${f.path}',
      sourceId: source.id,
      title: parsed.title,
      year: parsed.year,
      season: parsed.season,
      episode: parsed.episode,
      fileName: fileName,
      playUri: f.path,
      subtitleUri: subtitles[subKey],
      folderPath: f.parent.path,
    );
  }).toList();
}
