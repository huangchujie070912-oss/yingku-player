import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'filename_parser.dart';
import 'models.dart';
import 'scanner.dart' show subtitleExtensions, videoExtensions;
import 'store.dart';

/// 百度网盘开放平台官方授权来源。
///
/// 官方 API 只能访问 /apps/{app_name}/ 专属目录（网盘里显示为
/// 「我的应用数据/{app_name}」），用户需把片子复制到该目录。
/// AppKey/SecretKey/token 只存本机 Store，不进仓库、不打日志。
class BaiduException implements Exception {
  BaiduException(this.message, {this.needReauth = false});
  final String message;
  final bool needReauth;
  @override
  String toString() => message;
}

class BaiduToken {
  BaiduToken({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresInSeconds,
  });
  final String accessToken;
  final String refreshToken;
  final int expiresInSeconds;
}

/// 常见 errno 中文说明；查不到的原样显示 errno。
String baiduErrnoMessage(int errno, String? errmsg) {
  const known = <int, String>{
    -6: '身份验证失败，授权可能已失效，请重新授权',
    -7: '文件或目录不存在（请确认片子已复制到「我的应用数据」专属文件夹）',
    2: '参数错误',
    3: '接口不存在或未开通该权限',
    6: '无权限访问该接口',
    111: 'access_token 已过期',
    31034: '请求过于频繁，请稍后再试',
    31066: '文件不存在',
    31326: '命中反作弊策略，请稍后再试',
    42000: '请求过于频繁，请稍后再试',
    42001: '请求过于频繁，请稍后再试',
  };
  final text = known[errno];
  if (text != null) return '百度网盘：$text（errno $errno）';
  final extra = (errmsg == null || errmsg.isEmpty) ? '' : '：$errmsg';
  return '百度网盘请求失败（errno $errno$extra）';
}

Uri baiduAuthorizeUri(String appKey) =>
    Uri.https('openapi.baidu.com', '/oauth/2.0/authorize', {
      'response_type': 'code',
      'client_id': appKey.trim(),
      'redirect_uri': 'oob',
      'scope': 'basic,netdisk',
      'qrcode': '1',
    });

Uri baiduTokenUri({
  required String code,
  required String appKey,
  required String secretKey,
}) => Uri.https('openapi.baidu.com', '/oauth/2.0/token', {
  'grant_type': 'authorization_code',
  'code': code.trim(),
  'client_id': appKey.trim(),
  'client_secret': secretKey.trim(),
  'redirect_uri': 'oob',
});

Uri baiduRefreshUri({
  required String refreshToken,
  required String appKey,
  required String secretKey,
}) => Uri.https('openapi.baidu.com', '/oauth/2.0/token', {
  'grant_type': 'refresh_token',
  'refresh_token': refreshToken,
  'client_id': appKey.trim(),
  'client_secret': secretKey.trim(),
});

/// 解析 token 接口响应；OAuth 错误响应抛中文提示（不带密钥内容）。
BaiduToken parseBaiduToken(Map<String, dynamic> j) {
  final access = j['access_token'] as String?;
  if (access == null || access.isEmpty) {
    final err = j['error'] as String? ?? 'unknown';
    final desc = j['error_description'] as String? ?? '';
    throw BaiduException(
      '百度授权失败（$err${desc.isEmpty ? '' : '：$desc'}），'
      '请检查 AppKey/SecretKey 与授权码是否正确、授权码是否已过期（授权码只能用一次）',
      needReauth: true,
    );
  }
  return BaiduToken(
    accessToken: access,
    refreshToken: j['refresh_token'] as String? ?? '',
    expiresInSeconds: (j['expires_in'] as num?)?.toInt() ?? 0,
  );
}

class BaiduEntry {
  BaiduEntry({
    required this.fsId,
    required this.path,
    required this.fileName,
    required this.isDir,
    required this.size,
  });
  final int fsId;
  final String path;
  final String fileName;
  final bool isDir;
  final int size;
}

/// 解析 listall 响应。errno 非 0 抛 BaiduException。
({List<BaiduEntry> entries, bool hasMore}) parseBaiduListAll(
  Map<String, dynamic> j,
) {
  final errno = (j['errno'] as num?)?.toInt() ?? 0;
  if (errno != 0) {
    throw BaiduException(
      baiduErrnoMessage(errno, j['errmsg'] as String?),
      needReauth: errno == -6 || errno == 111,
    );
  }
  final entries = <BaiduEntry>[];
  for (final e in ((j['list'] as List?) ?? [])) {
    final m = Map<String, dynamic>.from(e as Map);
    entries.add(
      BaiduEntry(
        fsId: (m['fs_id'] as num?)?.toInt() ?? 0,
        path: m['path'] as String? ?? '',
        fileName: m['server_filename'] as String? ?? '',
        isDir: ((m['isdir'] as num?)?.toInt() ?? 0) == 1,
        size: (m['size'] as num?)?.toInt() ?? 0,
      ),
    );
  }
  final hasMore = ((j['has_more'] as num?)?.toInt() ?? 0) == 1;
  return (entries: entries, hasMore: hasMore);
}

/// 解析 filemetas 响应取 dlink，并拼上 access_token（百度下载要求）。
String parseBaiduDlink(Map<String, dynamic> j, String accessToken) {
  final errno = (j['errno'] as num?)?.toInt() ?? 0;
  if (errno != 0) {
    throw BaiduException(
      baiduErrnoMessage(errno, j['errmsg'] as String?),
      needReauth: errno == -6 || errno == 111,
    );
  }
  final list = (j['list'] as List?) ?? [];
  if (list.isEmpty) throw BaiduException('百度网盘：未找到该文件，可能已被移动或删除');
  final dlink =
      (Map<String, dynamic>.from(list.first as Map))['dlink'] as String?;
  if (dlink == null || dlink.isEmpty) {
    throw BaiduException('百度网盘：未返回下载地址（dlink），请稍后重试');
  }
  final sep = dlink.contains('?') ? '&' : '?';
  return '$dlink${sep}access_token=$accessToken';
}

String _ext(String name) {
  final i = name.lastIndexOf('.');
  return i < 0 ? '' : name.substring(i).toLowerCase();
}

String _stem(String name) {
  final i = name.lastIndexOf('.');
  return i < 0 ? name : name.substring(0, i);
}

String _dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// 把 listall 条目转成海报墙条目，匹配同目录同名（及语言后缀）外挂字幕。
/// playUri 用 baidu://fs_id 占位，播放时再换 dlink。
List<MediaItem> baiduEntriesToItems(MediaSource source, List<BaiduEntry> all) {
  final subtitles = <String, BaiduEntry>{};
  for (final e in all) {
    if (e.isDir || !subtitleExtensions.contains(_ext(e.fileName))) continue;
    final dir = _dirOf(e.path);
    subtitles['$dir|${_stem(e.fileName).toLowerCase()}'] = e;
    final stem = _stem(e.fileName);
    final dot = stem.lastIndexOf('.');
    if (dot > 0) {
      subtitles.putIfAbsent(
        '$dir|${stem.substring(0, dot).toLowerCase()}',
        () => e,
      );
    }
  }
  final items = <MediaItem>[];
  for (final e in all) {
    if (e.isDir || !videoExtensions.contains(_ext(e.fileName))) continue;
    final parsed = parseFileName(e.fileName);
    final sub =
        subtitles['${_dirOf(e.path)}|${_stem(e.fileName).toLowerCase()}'];
    items.add(
      MediaItem(
        id: '${source.id}:baidu:${e.fsId}',
        sourceId: source.id,
        title: parsed.title,
        year: parsed.year,
        season: parsed.season,
        episode: parsed.episode,
        fileName: e.fileName,
        playUri: 'baidu://${e.fsId}',
        subtitleUri: sub == null ? null : 'baidu://${sub.fsId}',
        isRemote: true,
        storageUri: 'baidu://${e.fsId}',
        storageSubtitleUri: sub == null ? null : 'baidu://${sub.fsId}',
      ),
    );
  }
  items.sort(
    (a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
  );
  return items;
}

/// 用系统浏览器打开 URL（跨平台）。
Future<void> openInBrowser(String url) async {
  if (Platform.isWindows) {
    await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
  } else if (Platform.isMacOS) {
    await Process.run('open', [url]);
  } else {
    await Process.run('xdg-open', [url]);
  }
}

class BaiduClient {
  BaiduClient(this.source, this.store, {http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final MediaSource source;
  final Store store;
  final http.Client _http;

  static const userAgent = 'pan.baidu.com';
  static final Map<String, Future<void>> _refreshLocks = {};

  String get appDir => '/apps/${source.appName}';

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final resp = await _http
        .get(uri, headers: {'User-Agent': userAgent})
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      // OAuth 错误也可能是 4xx + JSON，尽量解析出 error 字段。
      try {
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        if (j.containsKey('error')) return j;
      } catch (_) {}
      throw BaiduException('百度网盘请求失败：HTTP ${resp.statusCode}，请检查网络后重试');
    }
    try {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      throw BaiduException('百度网盘返回了无法解析的数据，请稍后重试');
    }
  }

  Future<void> _applyToken(BaiduToken t) async {
    source.accessToken = t.accessToken;
    if (t.refreshToken.isNotEmpty) source.refreshToken = t.refreshToken;
    source.tokenExpiresAtMs =
        DateTime.now().millisecondsSinceEpoch + t.expiresInSeconds * 1000;
    // refresh_token 单次有效：先落盘再使用新 token。
    await store.save();
  }

  /// 授权码换 token 并保存到来源。
  Future<void> exchangeCode(String code) async {
    final j = await _getJson(
      baiduTokenUri(
        code: code,
        appKey: source.appKey,
        secretKey: source.secretKey,
      ),
    );
    await _applyToken(parseBaiduToken(j));
  }

  bool get _tokenExpiringSoon {
    if (source.accessToken.isEmpty) return true;
    final remain =
        source.tokenExpiresAtMs - DateTime.now().millisecondsSinceEpoch;
    return remain < 5 * 60 * 1000;
  }

  /// 串行刷新 token（refresh_token 单次有效，避免并发刷新互相作废）。
  Future<void> refreshToken() {
    final key = source.id;
    final prev = _refreshLocks[key] ?? Future<void>.value();
    final next = prev.then((_) async {
      if (source.refreshToken.isEmpty) {
        throw BaiduException('百度网盘尚未授权，请在来源页完成授权', needReauth: true);
      }
      final j = await _getJson(
        baiduRefreshUri(
          refreshToken: source.refreshToken,
          appKey: source.appKey,
          secretKey: source.secretKey,
        ),
      );
      try {
        await _applyToken(parseBaiduToken(j));
      } on BaiduException {
        throw BaiduException('百度网盘授权已失效，请在来源页重新授权', needReauth: true);
      }
    });
    _refreshLocks[key] = next.catchError((_) {});
    return next;
  }

  Future<void> _ensureToken() async {
    if (source.accessToken.isEmpty && source.refreshToken.isEmpty) {
      throw BaiduException('百度网盘尚未授权，请在来源页完成授权', needReauth: true);
    }
    if (_tokenExpiringSoon) await refreshToken();
  }

  /// 带一次 token 失效重试的 API 调用。
  Future<Map<String, dynamic>> _api(Uri Function(String token) build) async {
    await _ensureToken();
    var j = await _getJson(build(source.accessToken));
    final errno = (j['errno'] as num?)?.toInt() ?? 0;
    if (errno == 111 || errno == -6) {
      await refreshToken();
      j = await _getJson(build(source.accessToken));
    }
    return j;
  }

  /// 递归扫描专属目录，返回视频条目（分页拉全）。
  Future<List<MediaItem>> listVideos() async {
    final all = <BaiduEntry>[];
    const limit = 1000;
    var start = 0;
    while (true) {
      final j = await _api(
        (token) => Uri.https('pan.baidu.com', '/rest/2.0/xpan/multimedia', {
          'method': 'listall',
          'path': appDir,
          'recursion': '1',
          'start': '$start',
          'limit': '$limit',
          'access_token': token,
        }),
      );
      final page = parseBaiduListAll(j);
      all.addAll(page.entries);
      if (!page.hasMore && page.entries.length < limit) break;
      if (page.entries.isEmpty) break;
      start += page.entries.length;
      if (all.length >= 10000) break;
    }
    return baiduEntriesToItems(source, all);
  }

  /// 取文件 dlink（播放/下载地址，带 UA 请求头使用）。
  Future<String> getDlink(int fsId) async {
    final j = await _api(
      (token) => Uri.https('pan.baidu.com', '/rest/2.0/xpan/multimedia', {
        'method': 'filemetas',
        'fsids': '[$fsId]',
        'dlink': '1',
        'access_token': token,
      }),
    );
    return parseBaiduDlink(j, source.accessToken);
  }

  /// 下载外挂字幕到临时文件（dlink 需 UA 头，播放器字幕轨无法带头）。
  Future<String> downloadSubtitleToTemp(int fsId, String fileName) async {
    final dlink = await getDlink(fsId);
    final resp = await _http
        .get(Uri.parse(dlink), headers: {'User-Agent': userAgent})
        .timeout(const Duration(seconds: 60));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw BaiduException('百度网盘字幕下载失败：HTTP ${resp.statusCode}');
    }
    final dir = await Directory.systemTemp.createTemp('yingku_sub');
    var safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final head = String.fromCharCodes(resp.bodyBytes.take(200));
    if (head.contains('[Script Info]') && !safeName.endsWith('.ass')) {
      safeName = '$safeName.ass';
    }
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(resp.bodyBytes);
    return file.path;
  }
}
