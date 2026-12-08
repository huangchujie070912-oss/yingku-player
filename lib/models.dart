import 'dart:convert';

enum SourceType { local, webdav }

class MediaSource {
  MediaSource({
    required this.id,
    required this.type,
    required this.name,
    required this.location,
    this.username = '',
    this.password = '',
  });

  final String id;
  final SourceType type;
  final String name;
  final String location; // 本地文件夹路径或 WebDAV 地址
  final String username;
  final String password;

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'location': location,
    'username': username,
    'password': password,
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
  });

  final String id;
  final String sourceId;
  final String title;
  final String playUri; // 本地文件路径或 http(s) URL
  final int? year;
  final int? season;
  final int? episode;
  final String fileName;
  final String? subtitleUri;
  final bool isRemote;
  String? posterUrl;
  String? overview;
  double? rating;

  String get displayTitle {
    final b = StringBuffer(title);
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
