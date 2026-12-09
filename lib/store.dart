import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// 本地 JSON 存储：来源、播放进度、TMDB Key 与刮削缓存。
/// 文件位置由外部注入（应用支持目录），便于单元测试。
class Store {
  Store(this.file);

  final File file;

  List<MediaSource> sources = [];
  Map<String, PlayProgress> progress = {};
  String tmdbApiKey = '';

  /// TMDB 镜像域名（留空用官方 api.themoviedb.org / image.tmdb.org），只存本机。
  String tmdbApiHost = '';
  String tmdbImageHost = '';

  /// 刮削缓存：cacheKey -> {posterUrl, overview, rating}
  Map<String, Map<String, dynamic>> scrapeCache = {};

  static String scrapeKey(String title, int? year) =>
      '${title.toLowerCase()}|${year ?? ''}';

  Future<void> load() async {
    if (!await file.exists()) return;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      sources = ((j['sources'] as List?) ?? [])
          .map((e) => MediaSource.fromJson(e as Map<String, dynamic>))
          .toList();
      progress = {
        for (final e in ((j['progress'] as List?) ?? []))
          (e as Map<String, dynamic>)['mediaId'] as String:
              PlayProgress.fromJson(e),
      };
      tmdbApiKey = j['tmdbApiKey'] as String? ?? '';
      tmdbApiHost = j['tmdbApiHost'] as String? ?? '';
      tmdbImageHost = j['tmdbImageHost'] as String? ?? '';
      scrapeCache = {
        for (final e in ((j['scrapeCache'] as Map?) ?? {}).entries)
          e.key as String: Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      // 损坏的存储文件不阻塞启动，按空数据处理。
    }
  }

  Future<void> save() async {
    await file.parent.create(recursive: true);
    final data = {
      'sources': sources.map((s) => s.toJson()).toList(),
      'progress': progress.values.map((p) => p.toJson()).toList(),
      'tmdbApiKey': tmdbApiKey,
      'tmdbApiHost': tmdbApiHost,
      'tmdbImageHost': tmdbImageHost,
      'scrapeCache': scrapeCache,
    };
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data));
    await tmp.rename(file.path);
  }

  void upsertProgress(PlayProgress p) {
    progress[p.mediaId] = p;
  }

  List<PlayProgress> recentProgress({int limit = 20}) {
    final list = progress.values.where((p) => !p.finished).toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list.take(limit).toList();
  }
}
