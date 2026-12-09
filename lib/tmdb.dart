import 'dart:convert';

import 'package:http/http.dart' as http;

import 'grouping.dart';
import 'store.dart';

/// TMDB 刮削：仅当用户在设置里填了自己的 API Key 时启用。
/// 按组刮削（电视剧 search/tv、电影 search/movie），结果缓存到本机，
/// 735 部量级也不会重复请求；调用方串行调用并限速。
class TmdbScraper {
  TmdbScraper(this.store);

  final Store store;

  bool get enabled => store.tmdbApiKey.trim().isNotEmpty;

  static String groupKey(MediaGroup g) =>
      '${g.isTv ? 'tv' : 'movie'}|${g.title.toLowerCase()}|${g.year ?? ''}';

  /// 为组补海报/简介/评分并同步到组内条目（继续观看用）。
  /// 返回 true 表示发起了网络请求（调用方据此限速等待）。
  Future<bool> enrichGroup(MediaGroup group) async {
    if (!enabled) return false;
    final key = groupKey(group);
    final cached = store.scrapeCache[key];
    if (cached != null) {
      _apply(group, cached);
      return false;
    }
    try {
      final uri = Uri.https(
        'api.themoviedb.org',
        '/3/search/${group.isTv ? 'tv' : 'movie'}',
        {
          'api_key': store.tmdbApiKey.trim(),
          'query': group.title,
          'language': 'zh-CN',
          if (group.year != null && !group.isTv) 'year': '${group.year}',
          if (group.year != null && group.isTv)
            'first_air_date_year': '${group.year}',
        },
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return true;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = (j['results'] as List?) ?? [];
      if (results.isEmpty) {
        // 未命中也缓存，避免每次刷新都重查
        store.scrapeCache[key] = {};
        return true;
      }
      final first = results.first as Map<String, dynamic>;
      final posterPath = first['poster_path'] as String?;
      final data = <String, dynamic>{
        'posterUrl': posterPath == null
            ? null
            : 'https://image.tmdb.org/t/p/w500$posterPath',
        'overview': first['overview'] as String?,
        'rating': (first['vote_average'] as num?)?.toDouble(),
      };
      store.scrapeCache[key] = data;
      _apply(group, data);
      return true;
    } catch (_) {
      // 刮削失败不影响播放，海报保持占位。
      return true;
    }
  }

  void _apply(MediaGroup group, Map<String, dynamic> data) {
    group.posterUrl = data['posterUrl'] as String?;
    group.overview = data['overview'] as String?;
    group.rating = (data['rating'] as num?)?.toDouble();
    for (final item in group.items) {
      item.posterUrl = group.posterUrl;
      item.overview = group.overview;
      item.rating = group.rating;
    }
  }
}
