import 'dart:convert';

enum SourceType { local, webdav, baidu }

class MediaSource {
  MediaSource({
    required this.id,
    required this.type,
    required this.name,
    required this.location,
    this.username = '',
    this.password = '',
    this.appName = '',
    this.appKey = '',
    this.secretKey = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.tokenExpiresAtMs = 0,
  });

  final String id;
  final SourceType type;
  final String name;
  final String location; // 本地文件夹路径或 WebDAV 地址
  final String username;
  final String password;

  // 百度网盘开放平台（仅 type == baidu 时使用，只存本机）
  final String appName;
  final String appKey;
  final String secretKey;
  String accessToken;
  String refreshToken;
  int tokenExpiresAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'location': location,
    'username': username,
    'password': password,
    if (appName.isNotEmpty) 'appName': appName,
    if (appKey.isNotEmpty) 'appKey': appKey,
    if (secretKey.isNotEmpty) 'secretKey': secretKey,
    if (accessToken.isNotEmpty) 'accessToken': accessToken,
    if (refreshToken.isNotEmpty) 'refreshToken': refreshToken,
    if (tokenExpiresAtMs > 0) 'tokenExpiresAtMs': tokenExpiresAtMs,
  };

  factory MediaSource.fromJson(Map<String, dynamic> j) => MediaSource(
    id: j['id'] as String,
    type: SourceType.values.firstWhere(
      (e) => e.name == j['type'],
      orElse: () => SourceType.local,
    ),
    name: j['name'] as String? ?? '',
    location: j['location'] as String? ?? '',
    username: j['username'] as String? ?? '',
    password: j['password'] as String? ?? '',
    appName: j['appName'] as String? ?? '',
    appKey: j['appKey'] as String? ?? '',
    secretKey: j['secretKey'] as String? ?? '',
    accessToken: j['accessToken'] as String? ?? '',
    refreshToken: j['refreshToken'] as String? ?? '',
    tokenExpiresAtMs: (j['tokenExpiresAtMs'] as num?)?.toInt() ?? 0,
  );
}

class MediaItem {
  MediaItem({
    required this.id,
    required this.sourceId,
    required this.title,
    required this.playUri,
    this.year,
    this.season,
    this.episode,
    this.fileName = '',
    this.subtitleUri,
    this.isRemote = false,
    this.posterUrl,
    this.overview,
    this.rating,
    this.storageUri,
    this.storageSubtitleUri,
    this.folderPath = '',
  });

  final String id;
  final String sourceId;
  final String title;
  final String playUri; // 本地文件路径或 http(s) URL
  final int? year;
  int? season;
  int? episode;
  final String fileName;
  final String? subtitleUri;
  final bool isRemote;
  String? posterUrl;
  String? overview;
  double? rating;

  /// 写入播放进度的稳定标识。百度 dlink 会过期，进度里存 baidu://fs_id，
  /// 播放时再换新 dlink；为空时用 playUri / subtitleUri。
  final String? storageUri;
  final String? storageSubtitleUri;

  /// 文件所在文件夹路径（百度为 /apps/... 逻辑路径，本地为真实路径，
  /// WebDAV 为 URL 路径）。分组整合以父文件夹为剧集组。
  final String folderPath;

  /// 分组后回填：所属剧集/电影组名与集号标签（如「第 3 集」），
  /// 用于播放页标题与继续观看显示「剧名 + 集号」。
  String? groupTitle;
  String? episodeLabel;

  String get progressUri => storageUri ?? playUri;
  String? get progressSubtitleUri => storageSubtitleUri ?? subtitleUri;

  String get displayTitle {
    final base = (groupTitle != null && groupTitle!.isNotEmpty)
        ? groupTitle!
        : title;
    if (episodeLabel != null && episodeLabel!.isNotEmpty) {
      return '$base $episodeLabel';
    }
    if (groupTitle != null && groupTitle!.isNotEmpty) return base;
    final b = StringBuffer(base);
    if (season != null && episode != null) {
      b.write(
        ' S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}',
      );
    } else if (episode != null) {
      b.write(' 第$episode集');
    }
    return b.toString();
  }
}

class PlayProgress {
  PlayProgress({
    required this.mediaId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAtMs,
    required this.title,
    required this.playUri,
    this.subtitleUri,
    this.posterUrl,
    this.isRemote = false,
    this.sourceId = '',
  });

  final String mediaId;
  int positionMs;
  int durationMs;
  int updatedAtMs;
  final String title;
  final String playUri;
  final String? subtitleUri;
  String? posterUrl;
  final bool isRemote;
  final String sourceId;

  double get fraction =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);
  bool get finished => durationMs > 0 && fraction > 0.95;

  Map<String, dynamic> toJson() => {
    'mediaId': mediaId,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'updatedAtMs': updatedAtMs,
    'title': title,
    'playUri': playUri,
    'subtitleUri': subtitleUri,
    'posterUrl': posterUrl,
    'isRemote': isRemote,
    'sourceId': sourceId,
  };

  factory PlayProgress.fromJson(Map<String, dynamic> j) => PlayProgress(
    mediaId: j['mediaId'] as String,
    positionMs: (j['positionMs'] as num?)?.toInt() ?? 0,
    durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
    updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
    title: j['title'] as String? ?? '',
    playUri: j['playUri'] as String? ?? '',
    subtitleUri: j['subtitleUri'] as String?,
    posterUrl: j['posterUrl'] as String?,
    isRemote: j['isRemote'] as bool? ?? false,
    sourceId: j['sourceId'] as String? ?? '',
  );

  String encode() => jsonEncode(toJson());
}
