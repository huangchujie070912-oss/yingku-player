import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'store.dart';

/// TMDB 刮削：仅当用户在设置里填了自己的 API Key 时启用。
class TmdbScraper {
  TmdbScraper(this.store);

  final Store store;

  bool get enabled => store.tmdbApiKey.trim().isNotEmpty;

  /// 为条目补海报/简介/评分；命中缓存直接用，不重复请求。
  Future<void> enrich(MediaItem item) async {
    if (!enabled) return;
    final key = Store.scrapeKey(item.title, item.year);
    final cached = store.scrapeCache[key];
    if (cached != null) {
      _apply(item, cached);
      return;
    }
    try {
      final isTv = item.season != null || item.episode != null;
      final uri = Uri.https(
        'api.themoviedb.org',
        '/3/search/${isTv ? 'tv' : 'movie'}',
        {
          'api_key': store.tmdbApiKey.trim(),
          'query': item.title,
          'language': 'zh-CN',
          if (item.year != null && !isTv) 'year': '${item.year}',
          if (item.year != null && isTv) 'first_air_date_year': '${item.year}',
        },
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = (j['results'] as List?) ?? [];
      if (results.isEmpty) {
        store.scrapeCache[key] = {};
        return;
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
      _apply(item, data);
    } catch (_) {
      // 刮削失败不影响播放，海报保持占位。
    }
  }

  void _apply(MediaItem item, Map<String, dynamic> data) {
    item.posterUrl = data['posterUrl'] as String?;
    item.overview = data['overview'] as String?;
    item.rating = (data['rating'] as num?)?.toDouble();
  }
}
