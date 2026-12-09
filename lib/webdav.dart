import 'dart:convert';

import 'package:http/http.dart' as http;

import 'filename_parser.dart';
import 'models.dart';
import 'scanner.dart' show videoExtensions;

class WebDavClient {
  WebDavClient(this.source);

  final MediaSource source;

  Map<String, String> get authHeaders {
    if (source.username.isEmpty) return {};
    final token = base64Encode(
      utf8.encode('${source.username}:${source.password}'),
    );
    return {'Authorization': 'Basic $token'};
  }

  Uri get _base {
    var loc = source.location.trim();
    if (!loc.endsWith('/')) loc = '$loc/';
    return Uri.parse(loc);
  }

  /// 递归列目录（广度优先，上限 2000 条），返回视频文件列表。
  Future<List<MediaItem>> listVideos() async {
    final items = <MediaItem>[];
    final queue = <Uri>[_base];
    var visited = 0;
    while (queue.isNotEmpty && visited < 200) {
      final dir = queue.removeAt(0);
      visited++;
      final entries = await _propfind(dir);
      for (final e in entries) {
        if (e.isCollection) {
          if (e.uri != dir) queue.add(e.uri);
        } else {
          final name = Uri.decodeComponent(e.uri.pathSegments.last);
          final ext = name.contains('.')
              ? '.${name.split('.').last.toLowerCase()}'
              : '';
          if (videoExtensions.contains(ext)) {
            final parsed = parseFileName(name);
            items.add(
              MediaItem(
                id: '${source.id}:${e.uri}',
                sourceId: source.id,
                title: parsed.title,
                year: parsed.year,
                season: parsed.season,
                episode: parsed.episode,
                fileName: name,
                playUri: e.uri.toString(),
                isRemote: true,
                folderPath: Uri.decodeComponent(
                  e.uri.path.substring(0, e.uri.path.lastIndexOf('/')),
                ),
              ),
            );
          }
        }
        if (items.length >= 2000) break;
      }
    }
    items.sort(
      (a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
    );
    return items;
  }

  Future<List<_DavEntry>> _propfind(Uri uri) async {
    final request = http.Request('PROPFIND', uri)
      ..headers.addAll({
        ...authHeaders,
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      })
      ..body =
          '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>';
    final streamed = await request.send().timeout(const Duration(seconds: 20));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('WebDAV 请求失败：HTTP ${streamed.statusCode}');
    }
    return _parseMultiStatus(body, uri);
  }

  List<_DavEntry> _parseMultiStatus(String xml, Uri requestUri) {
    final entries = <_DavEntry>[];
    final responseRe = RegExp(
      r'<(?:\w+:)?response[^>]*>(.*?)</(?:\w+:)?response>',
      dotAll: true,
    );
    final hrefRe = RegExp(
      r'<(?:\w+:)?href[^>]*>(.*?)</(?:\w+:)?href>',
      dotAll: true,
    );
    final collectionRe = RegExp(r'<(?:\w+:)?collection\s*/>');
    for (final m in responseRe.allMatches(xml)) {
      final block = m.group(1)!;
      final href = hrefRe.firstMatch(block)?.group(1)?.trim();
      if (href == null || href.isEmpty) continue;
      final resolved = requestUri.resolve(href);
      entries.add(_DavEntry(resolved, collectionRe.hasMatch(block)));
    }
    return entries;
  }
}

class _DavEntry {
  _DavEntry(this.uri, this.isCollection);
  final Uri uri;
  final bool isCollection;
}
