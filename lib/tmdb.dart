import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'filename_parser.dart';
import 'grouping.dart';
import 'store.dart';

/// 一次刮削的结果：是否发了网络请求（调用方限速用）、失败原因（中文）。
class ScrapeResult {
  const ScrapeResult({this.requested = false, this.error});
  final bool requested;
  final String? error;
}

/// TMDB 刮削：仅当用户在设置里填了自己的 API Key 时启用。
/// 按组刮削（电视剧 search/tv、电影 search/movie），搜索词先清洗
/// 脏组名（序号/【年份/规格噪音），结果缓存到本机；失败原因返回
/// 给界面显示，不再静默。API/图片域名可配镜像（官方域名可能连不上）。
class TmdbScraper {
  TmdbScraper(
    this.store, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final Store store;
  final http.Client _client;
  final Duration timeout;

  static const defaultApiHost = 'api.themoviedb.org';
  static const defaultImageHost = 'image.tmdb.org';

  bool get enabled => store.tmdbApiKey.trim().isNotEmpty;
  String get apiHost => normalizeHost(store.tmdbApiHost, defaultApiHost);
  String get imageHost => normalizeHost(store.tmdbImageHost, defaultImageHost);

  /// 域名输入归一化：允许填 `api.themoviedb.org`、
  /// `https://镜像域名/`、`镜像域名:8443`，统一成 scheme://host[:port]。
  static String normalizeHost(String input, String fallback) {
    var s = input.trim();
    if (s.isEmpty) s = fallback;
    if (!s.contains('://')) s = 'https://$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return 'https://$fallback';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  Uri _apiUri(String path, Map<String, String> query) =>
      Uri.parse('$apiHost$path').replace(queryParameters: query);

  String posterUrlFor(String posterPath) => '$imageHost/t/p/w500$posterPath';

  static String groupKey(MediaGroup g) {
    final c = cleanScrapeQuery(g.title, knownYear: g.year);
    return '${g.isTv ? 'tv' : 'movie'}|${c.query.toLowerCase()}|${c.year ?? ''}';
  }

  /// 清掉「未命中」缓存（空记录或无海报），让重新刮削能重试。
  /// 返回清掉的条数。Key/镜像变更时也应调用。
  static int clearMissCache(Store store) {
    final before = store.scrapeCache.length;
    store.scrapeCache.removeWhere(
      (_, v) =>
          v.isEmpty || (v['posterPath'] == null && v['posterUrl'] == null),
    );
    return before - store.scrapeCache.length;
  }

  String _classifyError(Object e) {
    if (e is TimeoutException) {
      return '连接 TMDB 超时（$apiHost），请检查网络，或在设置里填镜像地址';
    }
    if (e is SocketException ||
        e is HandshakeException ||
        e is http.ClientException) {
      return '网络连不上 TMDB（$apiHost 可能被墙），请开代理或在设置里填镜像地址';
    }
    return 'TMDB 请求失败：$e';
  }

  String? _statusError(int status) {
    if (status == 200) return null;
    if (status == 401) {
      return 'TMDB Key 无效（401），请确认填的是短的「API 密钥」，不是长的读访问令牌';
    }
    if (status == 404) return 'TMDB 接口不存在（404），请检查镜像地址是否填对';
    if (status == 429) return 'TMDB 请求过频（429），稍后再刷新媒体库';
    return 'TMDB 返回 HTTP $status';
  }

  /// 设置页「测试连接」：真实请求一次 configuration，中文报告结果。
  Future<String> testConnection() async {
    if (!enabled) return '还没填 TMDB API Key';
    try {
      final resp = await _client
          .get(
            _apiUri('/3/configuration', {'api_key': store.tmdbApiKey.trim()}),
          )
          .timeout(timeout);
      final err = _statusError(resp.statusCode);
      if (err != null) return err;
      return '连接成功，Key 有效（$apiHost）';
    } catch (e) {
      return _classifyError(e);
    }
  }

  /// 为组补海报/简介/评分并同步到组内条目（继续观看用）。
  Future<ScrapeResult> enrichGroup(MediaGroup group) async {
    if (!enabled) return const ScrapeResult();
    final cleaned = cleanScrapeQuery(group.title, knownYear: group.year);
    if (cleaned.query.isEmpty) {
      // 组名无可搜片名（如 4K.mkv），跳过不报错
      return const ScrapeResult();
    }
    final key = groupKey(group);
    final cached = store.scrapeCache[key];
    if (cached != null) {
      _apply(group, cached);
      return const ScrapeResult();
    }
    // 尝试顺序：清洗词+年份 → 清洗词 → 纯中文兜底+年份 → 纯中文兜底
    final fallback = cjkOnlyQuery(cleaned.query);
    final attempts = <({String q, int? year})>[
      (q: cleaned.query, year: cleaned.year),
      if (cleaned.year != null) (q: cleaned.query, year: null),
      if (fallback.isNotEmpty) (q: fallback, year: cleaned.year),
      if (fallback.isNotEmpty && cleaned.year != null)
        (q: fallback, year: null),
    ];
    try {
      for (final a in attempts) {
        final uri = _apiUri('/3/search/${group.isTv ? 'tv' : 'movie'}', {
          'api_key': store.tmdbApiKey.trim(),
          'query': a.q,
          'language': 'zh-CN',
          if (a.year != null && !group.isTv) 'year': '${a.year}',
          if (a.year != null && group.isTv) 'first_air_date_year': '${a.year}',
        });
        final resp = await _client.get(uri).timeout(timeout);
        final err = _statusError(resp.statusCode);
        if (err != null) {
          // Key/网络类错误不缓存未命中，修好后刷新即可重试
          return ScrapeResult(requested: true, error: err);
        }
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        final results = (j['results'] as List?) ?? [];
        if (results.isEmpty) continue;
        final first = results.first as Map<String, dynamic>;
        final data = <String, dynamic>{
          'posterPath': first['poster_path'] as String?,
          'overview': first['overview'] as String?,
          'rating': (first['vote_average'] as num?)?.toDouble(),
        };
        store.scrapeCache[key] = data;
        _apply(group, data);
        return const ScrapeResult(requested: true);
      }
      // 全部尝试未命中才缓存，避免每次刷新重查；重新刮削可清掉重试
      store.scrapeCache[key] = {};
      return const ScrapeResult(requested: true);
    } catch (e) {
      return ScrapeResult(requested: true, error: _classifyError(e));
    }
  }

  void _apply(MediaGroup group, Map<String, dynamic> data) {
    final posterPath = data['posterPath'] as String?;
    // 优先用 posterPath 按当前图片域名拼（换镜像后旧缓存也能用），
    // 兼容旧版缓存里写死的 posterUrl。
    group.posterUrl = posterPath != null
        ? posterUrlFor(posterPath)
        : data['posterUrl'] as String?;
    group.overview = data['overview'] as String?;
    group.rating = (data['rating'] as num?)?.toDouble();
    for (final item in group.items) {
      item.posterUrl = group.posterUrl;
      item.overview = group.overview;
      item.rating = group.rating;
    }
  }
}
