import 'package:material_ui/material_ui.dart';

import 'grouping.dart';
import 'models.dart';
import 'store.dart';

/// 影片详情页：一部剧一个页面，选集播放；电影一个播放按钮。
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.group,
    required this.store,
    required this.sourceLabel,
    required this.onPlay,
  });

  final MediaGroup group;
  final Store store;
  final String sourceLabel;

  /// 由首页提供（处理百度 dlink 换取、WebDAV 头等）。
  final Future<void> Function(MediaItem item) onPlay;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  MediaGroup get group => widget.group;

  Future<void> _play(MediaItem item) async {
    await widget.onPlay(item);
    if (mounted) setState(() {}); // 回来刷新集数进度
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(group.title, overflow: TextOverflow.ellipsis),
        backgroundColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 170,
                  height: 255,
                  child: group.posterUrl != null
                      ? Image.network(
                          group.posterUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _placeholder(),
                        )
                      : _placeholder(),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip(group.isTv ? '电视剧' : '电影'),
                        if (group.year != null) _chip('${group.year}'),
                        if (group.isTv) _chip(group.subtitle),
                        if (group.rating != null)
                          _chip('★ ${group.rating!.toStringAsFixed(1)}'),
                        _chip(widget.sourceLabel),
                      ],
                    ),
                    if (group.overview != null &&
                        group.overview!.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        group.overview!,
                        style: const TextStyle(
                          color: Colors.white70,
                          height: 1.6,
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 16),
                      const Text(
                        '暂无简介。在「设置」填入 TMDB API Key 后会自动匹配海报、评分与简介。',
                        style: TextStyle(color: Colors.white38),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (!group.isTv && group.items.isNotEmpty)
                      FilledButton.icon(
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('播放'),
                        onPressed: () => _play(group.items.first),
                      ),
                    if (group.isTv && group.items.isNotEmpty)
                      FilledButton.icon(
                        icon: const Icon(Icons.play_arrow),
                        label: Text(_continueLabel()),
                        onPressed: () => _play(_continueItem()),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (group.isTv) ...[
            const SizedBox(height: 32),
            Text(
              '选集（共 ${group.episodeCount} 集）',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            for (final item in group.items) _episodeTile(item),
          ],
        ],
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: const Color(0xFF23232C),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.movie, size: 48, color: Colors.white24),
          const SizedBox(height: 12),
          Text(
            group.title,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF23232C),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white70, fontSize: 13),
      ),
    );
  }

  /// 继续播放：最近看过且没看完的那一集，否则第一集。
  MediaItem _continueItem() {
    MediaItem? best;
    var bestAt = -1;
    for (final item in group.items) {
      final p = widget.store.progress[item.id];
      if (p != null && !p.finished && p.updatedAtMs > bestAt) {
        best = item;
        bestAt = p.updatedAtMs;
      }
    }
    return best ?? group.items.first;
  }

  String _continueLabel() {
    final item = _continueItem();
    final p = widget.store.progress[item.id];
    if (p != null && !p.finished && p.positionMs > 5000) {
      return '继续播放 ${item.episodeLabel ?? ''}';
    }
    return '播放 ${item.episodeLabel ?? '第 1 集'}';
  }

  Widget _episodeTile(MediaItem item) {
    final p = widget.store.progress[item.id];
    final watched = p != null && p.finished;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          watched ? Icons.check_circle : Icons.play_circle_outline,
          color: watched ? Colors.white38 : const Color(0xFFE8B34B),
        ),
        title: Text(item.episodeLabel ?? item.fileName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
            if (p != null && !p.finished && p.durationMs > 0) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(value: p.fraction, minHeight: 3),
            ],
          ],
        ),
        trailing: watched
            ? const Text('已看完', style: TextStyle(color: Colors.white38))
            : null,
        onTap: () => _play(item),
      ),
    );
  }
}
