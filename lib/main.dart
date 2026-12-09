import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'baidu.dart';
import 'detail_page.dart';
import 'grouping.dart';
import 'models.dart';
import 'player_page.dart';
import 'scanner.dart';
import 'store.dart';
import 'tmdb.dart';
import 'webdav.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
    await windowManager.setTitle('影库');
    await windowManager.setMinimumSize(const Size(960, 600));
  }
  final supportDir = await getApplicationSupportDirectory();
  final store = Store(File('${supportDir.path}/yingku_store.json'));
  await store.load();
  runApp(YingKuApp(store: store));
}

class YingKuApp extends StatelessWidget {
  const YingKuApp({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '影库',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF101014),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFE8B34B),
          surface: Color(0xFF1A1A20),
        ),
        useMaterial3: true,
      ),
      home: HomePage(store: store),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});
  final Store store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<MediaGroup> _groups = [];
  bool _loading = false;
  String? _error;
  int _tab = 0; // 0 媒体库 1 来源 2 设置
  int _kindFilter = 0; // 0 全部 1 电影 2 电视剧
  String _query = '';
  final _searchCtrl = TextEditingController();
  String? _scrapeError;
  int _scrapeGen = 0;
  late final _tmdbKeyCtrl = TextEditingController(text: store.tmdbApiKey);
  late final _tmdbApiHostCtrl = TextEditingController(text: store.tmdbApiHost);
  late final _tmdbImageHostCtrl = TextEditingController(
    text: store.tmdbImageHost,
  );
  String? _tmdbTestResult;
  bool _tmdbTesting = false;

  Store get store => widget.store;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final all = <MediaItem>[];
    final errors = <String>[];
    for (final source in store.sources) {
      try {
        switch (source.type) {
          case SourceType.local:
            all.addAll(await scanLocalFolder(source));
          case SourceType.webdav:
            all.addAll(await WebDavClient(source).listVideos());
          case SourceType.baidu:
            all.addAll(await BaiduClient(source, store).listVideos());
        }
      } catch (e) {
        errors.add('${source.name}：$e');
      }
    }
    final groups = groupItems(all, rootFolders: _rootFolders());
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _loading = false;
      _error = errors.isEmpty ? null : errors.join('\n');
    });
    _scrapeAll(groups);
  }

  Map<String, String> _rootFolders() => {
    for (final s in store.sources)
      s.id: switch (s.type) {
        SourceType.local => s.location,
        SourceType.baidu => '/apps/${s.appName}',
        SourceType.webdav => Uri.decodeComponent(
          Uri.tryParse(s.location)?.path ?? '',
        ),
      },
  };

  /// 按组串行刮削 + 限速；缓存命中不发请求。失败原因汇总显示在
  /// 媒体库顶部，不再静默（Key 无效/网络连不上要让用户看见）。
  Future<void> _scrapeAll(List<MediaGroup> groups) async {
    final gen = ++_scrapeGen;
    final scraper = TmdbScraper(store);
    if (!scraper.enabled) {
      if (mounted && _scrapeError != null) {
        setState(() => _scrapeError = null);
      }
      return;
    }
    if (mounted && _scrapeError != null) {
      setState(() => _scrapeError = null);
    }
    String? firstError;
    var sinceRefresh = 0;
    for (final group in groups) {
      if (gen != _scrapeGen) return; // 已有更新一轮刮削，旧的作废
      final result = await scraper.enrichGroup(group);
      if (result.error != null) {
        firstError ??= result.error;
        // Key 无效/连不上时继续刮只会重复失败，停下来报告
        break;
      }
      if (result.requested) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (++sinceRefresh >= 12) {
        sinceRefresh = 0;
        if (mounted) setState(() {});
      }
    }
    await store.save();
    if (!mounted || gen != _scrapeGen) return;
    setState(() {
      _scrapeError = firstError == null
          ? null
          : '海报刮削失败：$firstError（到设置页可测试连接/填镜像）';
    });
  }

  Map<String, String>? _headersFor(MediaItem item) {
    if (!item.isRemote) return null;
    final source = store.sources
        .where((s) => s.id == item.sourceId)
        .firstOrNull;
    if (source == null || source.type != SourceType.webdav) return null;
    final headers = WebDavClient(source).authHeaders;
    return headers.isEmpty ? null : headers;
  }

  Future<void> _play(MediaItem item) async {
    var playItem = item;
    var headers = _headersFor(item);
    final source = store.sources
        .where((s) => s.id == item.sourceId)
        .firstOrNull;
    if (source != null && source.type == SourceType.baidu) {
      try {
        playItem = await _resolveBaiduItem(source, item);
        headers = {'User-Agent': BaiduClient.userAgent};
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          item: playItem,
          store: store,
          httpHeaders: headers,
          onResolveRetry: (source != null && source.type == SourceType.baidu)
              ? () async {
                  final fresh = await _resolveBaiduItem(source, item);
                  return (
                    item: fresh,
                    headers: {'User-Agent': BaiduClient.userAgent},
                  );
                }
              : null,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openGroup(MediaGroup group) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailPage(
          group: group,
          store: store,
          sourceLabel: _sourceLabel(group.sourceId),
          onPlay: _play,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  String _sourceLabel(String sourceId) {
    final source = store.sources.where((s) => s.id == sourceId).firstOrNull;
    return switch (source?.type) {
      SourceType.baidu => '百度网盘',
      SourceType.webdav => 'WebDAV',
      SourceType.local => '本地',
      null => '',
    };
  }

  /// 百度条目播放前换 dlink；外挂字幕下载到临时文件加载。
  Future<MediaItem> _resolveBaiduItem(
    MediaSource source,
    MediaItem item,
  ) async {
    final client = BaiduClient(source, store);
    final fsId = int.tryParse(item.progressUri.replaceFirst('baidu://', ''));
    if (fsId == null) throw BaiduException('百度网盘条目数据异常，请重新扫描');
    final dlink = await client.getDlink(fsId);
    String? subPath;
    final subUri = item.progressSubtitleUri;
    if (subUri != null && subUri.startsWith('baidu://')) {
      final subFsId = int.tryParse(subUri.replaceFirst('baidu://', ''));
      if (subFsId != null) {
        try {
          subPath = await client.downloadSubtitleToTemp(
            subFsId,
            'subtitle${subUri.hashCode}.srt',
          );
        } catch (_) {
          subPath = null; // 字幕失败不阻塞播放
        }
      }
    }
    return MediaItem(
        id: item.id,
        sourceId: item.sourceId,
        title: item.title,
        year: item.year,
        season: item.season,
        episode: item.episode,
        fileName: item.fileName,
        playUri: dlink,
        subtitleUri: subPath,
        isRemote: true,
        posterUrl: item.posterUrl,
        overview: item.overview,
        rating: item.rating,
        storageUri: item.progressUri,
        storageSubtitleUri: item.progressSubtitleUri,
        folderPath: item.folderPath,
      )
      ..groupTitle = item.groupTitle
      ..episodeLabel = item.episodeLabel;
  }

  Future<void> _playProgress(PlayProgress p) async {
    final item = MediaItem(
      id: p.mediaId,
      sourceId: p.sourceId,
      title: p.title,
      playUri: p.playUri,
      subtitleUri: p.subtitleUri,
      posterUrl: p.posterUrl,
      isRemote: p.isRemote,
      storageUri: p.playUri,
      storageSubtitleUri: p.subtitleUri,
    );
    await _play(item);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            backgroundColor: const Color(0xFF14141A),
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            labelType: NavigationRailLabelType.all,
            leading: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: [
                  Icon(Icons.local_movies, size: 34, color: Color(0xFFE8B34B)),
                  SizedBox(height: 6),
                  Text(
                    '影库',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.grid_view),
                label: Text('媒体库'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.folder_open),
                label: Text('来源'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.settings),
                label: Text('设置'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: switch (_tab) {
              0 => _buildLibrary(),
              1 => _buildSources(),
              _ => _buildSettings(),
            },
          ),
        ],
      ),
    );
  }

  List<MediaGroup> get _visibleGroups {
    final q = _query.trim().toLowerCase();
    return _groups.where((g) {
      if (_kindFilter == 1 && g.isTv) return false;
      if (_kindFilter == 2 && !g.isTv) return false;
      if (q.isEmpty) return true;
      if (g.title.toLowerCase().contains(q)) return true;
      return g.items.any((e) => e.fileName.toLowerCase().contains(q));
    }).toList();
  }

  Widget _buildLibrary() {
    final recent = store.recentProgress();
    final visible = _visibleGroups;
    final movieCount = _groups.where((g) => !g.isTv).length;
    final tvCount = _groups.length - movieCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Row(
            children: [
              const Text(
                '媒体库',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 12),
              Text(
                '${_groups.length} 部（电影 $movieCount · 电视剧 $tvCount）',
                style: const TextStyle(color: Colors.white54),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: '重新扫描',
                onPressed: _loading ? null : _refresh,
              ),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('添加来源'),
                onPressed: () => setState(() => _tab = 1),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
          child: Row(
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('全部')),
                  ButtonSegment(value: 1, label: Text('电影')),
                  ButtonSegment(value: 2, label: Text('电视剧')),
                ],
                selected: {_kindFilter},
                onSelectionChanged: (v) =>
                    setState(() => _kindFilter = v.first),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: '搜索剧名/片名…',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        if (_scrapeError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Text(
              _scrapeError!,
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 13),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: _groups.isEmpty && !_loading
              ? const Center(
                  child: Text(
                    '还没有影片\n去「来源」添加本地文件夹、WebDAV 或百度网盘',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 16),
                  ),
                )
              : CustomScrollView(
                  slivers: [
                    if (recent.isNotEmpty && _query.isEmpty) ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(24, 12, 24, 12),
                          child: Text(
                            '继续观看',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 150,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            itemCount: recent.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 14),
                            itemBuilder: (context, i) =>
                                _continueCard(recent[i]),
                          ),
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                        child: Text(
                          switch (_kindFilter) {
                            1 => '电影（$movieCount 部）',
                            2 => '电视剧（$tvCount 部）',
                            _ => '全部影片（${visible.length} 部）',
                          },
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    if (visible.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            '没有符合条件的影片，换个关键词试试',
                            style: TextStyle(color: Colors.white54),
                          ),
                        ),
                      )
                    else
                      // SliverGrid.builder 懒加载：735 部也只构建可见卡片
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 190,
                                childAspectRatio: 0.62,
                                crossAxisSpacing: 16,
                                mainAxisSpacing: 16,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (context, i) => _groupCard(visible[i]),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _posterPlaceholder(String title) {
    return Container(
      color: const Color(0xFF23232C),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.movie, size: 44, color: Colors.white24),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _groupCard(MediaGroup group) {
    return InkWell(
      onTap: () => _openGroup(group),
      borderRadius: BorderRadius.circular(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  group.posterUrl != null
                      ? Image.network(
                          group.posterUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              _posterPlaceholder(group.title),
                        )
                      : _posterPlaceholder(group.title),
                  if (group.rating != null)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '★ ${group.rating!.toStringAsFixed(1)}',
                          style: const TextStyle(
                            color: Color(0xFFE8B34B),
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  if (group.isTv)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '电视剧',
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            group.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
          Text(
            [
              group.subtitle,
              if (group.year != null && group.isTv) '${group.year}',
              _sourceLabel(group.sourceId),
            ].where((e) => e.isNotEmpty).join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _continueCard(PlayProgress p) {
    return InkWell(
      onTap: () => _playProgress(p),
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 220,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: p.posterUrl != null
                    ? Image.network(
                        p.posterUrl!,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        errorBuilder: (_, _, _) => _posterPlaceholder(p.title),
                      )
                    : _posterPlaceholder(p.title),
              ),
            ),
            const SizedBox(height: 6),
            Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: p.fraction, minHeight: 3),
          ],
        ),
      ),
    );
  }

  Widget _buildSources() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          '来源',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.folder),
              label: const Text('添加本地文件夹'),
              onPressed: _addLocalFolder,
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.cloud_outlined),
              label: const Text('添加 WebDAV'),
              onPressed: _addWebDav,
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.cloud_queue),
              label: const Text('添加百度网盘'),
              onPressed: () => _addBaidu(),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (store.sources.isEmpty)
          const Text('暂无来源', style: TextStyle(color: Colors.white54)),
        for (final s in store.sources)
          Card(
            child: ListTile(
              leading: Icon(switch (s.type) {
                SourceType.local => Icons.folder,
                SourceType.webdav => Icons.cloud,
                SourceType.baidu => Icons.cloud_queue,
              }),
              title: Text(s.name),
              subtitle: Text(
                s.type == SourceType.baidu
                    ? '百度网盘专属目录 /apps/${s.appName}'
                          '${s.accessToken.isEmpty ? '（未授权）' : '（已授权）'}'
                    : s.location,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (s.type == SourceType.baidu)
                    IconButton(
                      icon: const Icon(Icons.key_outlined),
                      tooltip: '重新授权',
                      onPressed: () => _addBaidu(existing: s),
                    ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '移除来源',
                    onPressed: () async {
                      // 移除来源同时清掉其密钥/token（存在来源记录里）
                      // 与该来源的播放进度。
                      store.sources.remove(s);
                      store.progress.removeWhere((_, p) => p.sourceId == s.id);
                      await store.save();
                      _refresh();
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _addLocalFolder() async {
    final uri = await FilePicker.pickDirectory(dialogTitle: '选择影片文件夹');
    if (uri == null) return;
    final path = uri.toFilePath();
    final name =
        path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).lastOrNull ??
        path;
    store.sources.add(
      MediaSource(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        type: SourceType.local,
        name: name,
        location: path,
      ),
    );
    await store.save();
    setState(() => _tab = 0);
    _refresh();
  }

  Future<void> _addWebDav() async {
    final urlCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加 WebDAV 来源'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: '地址',
                  hintText: 'https://example.com/dav/',
                ),
              ),
              TextField(
                controller: userCtrl,
                decoration: const InputDecoration(labelText: '账号'),
              ),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: '密码'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (ok != true || urlCtrl.text.trim().isEmpty) return;
    final uri = Uri.tryParse(urlCtrl.text.trim());
    store.sources.add(
      MediaSource(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        type: SourceType.webdav,
        name: uri?.host ?? 'WebDAV',
        location: urlCtrl.text.trim(),
        username: userCtrl.text.trim(),
        password: passCtrl.text,
      ),
    );
    await store.save();
    setState(() => _tab = 0);
    _refresh();
  }

  /// 添加/重新授权百度网盘来源（官方开放平台，专属目录）。
  Future<void> _addBaidu({MediaSource? existing}) async {
    final appNameCtrl = TextEditingController(text: existing?.appName ?? '');
    final appKeyCtrl = TextEditingController(text: existing?.appKey ?? '');
    final secretCtrl = TextEditingController(text: existing?.secretKey ?? '');
    final codeCtrl = TextEditingController();
    String? dialogError;
    var busy = false;
    final done = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? '添加百度网盘' : '百度网盘重新授权'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '官方授权版只能访问专属目录：请先在 pan.baidu.com/union '
                    '注册个人开发者并创建一个应用，然后把片子复制到网盘的'
                    '「我的应用数据/应用名称」文件夹。密钥只保存在本机。',
                    style: TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: appNameCtrl,
                    decoration: const InputDecoration(
                      labelText: '应用名称（app_name，与控制台一致）',
                    ),
                  ),
                  TextField(
                    controller: appKeyCtrl,
                    decoration: const InputDecoration(labelText: 'AppKey'),
                  ),
                  TextField(
                    controller: secretCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'SecretKey'),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('打开授权页面（扫码/登录）'),
                    onPressed: () async {
                      if (appKeyCtrl.text.trim().isEmpty) {
                        setDialogState(() => dialogError = '请先填 AppKey');
                        return;
                      }
                      setDialogState(() => dialogError = null);
                      await openInBrowser(
                        baiduAuthorizeUri(appKeyCtrl.text).toString(),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '在浏览器里登录百度账号并同意授权，页面会显示授权码，复制粘贴到下面：',
                    style: TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(labelText: '授权码'),
                  ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      dialogError!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final appName = appNameCtrl.text.trim();
                      final appKey = appKeyCtrl.text.trim();
                      final secret = secretCtrl.text.trim();
                      final code = codeCtrl.text.trim();
                      if (appName.isEmpty ||
                          appKey.isEmpty ||
                          secret.isEmpty ||
                          code.isEmpty) {
                        setDialogState(
                          () => dialogError = '应用名称、AppKey、SecretKey、授权码都要填',
                        );
                        return;
                      }
                      setDialogState(() {
                        busy = true;
                        dialogError = null;
                      });
                      final source =
                          existing ??
                          MediaSource(
                            id: DateTime.now().millisecondsSinceEpoch
                                .toString(),
                            type: SourceType.baidu,
                            name: '百度网盘',
                            location: '/apps/$appName',
                            appName: appName,
                            appKey: appKey,
                            secretKey: secret,
                          );
                      try {
                        await BaiduClient(source, store).exchangeCode(code);
                      } catch (e) {
                        setDialogState(() {
                          busy = false;
                          dialogError = '$e';
                        });
                        return;
                      }
                      if (existing == null) store.sources.add(source);
                      await store.save();
                      if (context.mounted) Navigator.pop(context, true);
                    },
              child: Text(busy ? '授权中…' : '完成授权'),
            ),
          ],
        ),
      ),
    );
    if (done == true) {
      setState(() => _tab = 0);
      _refresh();
    }
  }

  Future<void> _saveTmdbSettings({bool rescrape = true}) async {
    final newKey = _tmdbKeyCtrl.text.trim();
    final newApiHost = _tmdbApiHostCtrl.text.trim();
    final newImageHost = _tmdbImageHostCtrl.text.trim();
    final changed =
        newKey != store.tmdbApiKey ||
        newApiHost != store.tmdbApiHost ||
        newImageHost != store.tmdbImageHost;
    store.tmdbApiKey = newKey;
    store.tmdbApiHost = newApiHost;
    store.tmdbImageHost = newImageHost;
    if (changed) {
      // Key/镜像变了，旧的未命中缓存作废，立即重试
      TmdbScraper.clearMissCache(store);
    }
    await store.save();
    if (rescrape) _scrapeAll(_groups);
  }

  Widget _buildSettings() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          '设置',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 20),
        const Text(
          'TMDB 海报刮削',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          '填入你自己的 TMDB API Key（短的那串「API 密钥」，不是长的读访问令牌）后，媒体库会自动匹配海报、简介和评分；不填则使用占位海报。Key 只保存在本机。申请地址：themoviedb.org 设置 → API。官方域名连不上时，可填镜像地址。',
          style: TextStyle(color: Colors.white60),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tmdbKeyCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'TMDB API Key',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _tmdbApiHostCtrl,
                decoration: const InputDecoration(
                  labelText: 'TMDB API 地址（可选）',
                  hintText: 'api.themoviedb.org',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _tmdbImageHostCtrl,
                decoration: const InputDecoration(
                  labelText: 'TMDB 图片地址（可选）',
                  hintText: 'image.tmdb.org',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: () async {
                await _saveTmdbSettings();
                if (!mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已保存，正在刮削海报')));
              },
              child: const Text('保存并刮削'),
            ),
            OutlinedButton(
              onPressed: _tmdbTesting
                  ? null
                  : () async {
                      setState(() {
                        _tmdbTesting = true;
                        _tmdbTestResult = '正在测试连接…';
                      });
                      await _saveTmdbSettings(rescrape: false);
                      final result = await TmdbScraper(store).testConnection();
                      if (!mounted) return;
                      setState(() {
                        _tmdbTesting = false;
                        _tmdbTestResult = result;
                      });
                    },
              child: Text(_tmdbTesting ? '测试中…' : '测试连接'),
            ),
            OutlinedButton(
              onPressed: () async {
                await _saveTmdbSettings(rescrape: false);
                final cleared = TmdbScraper.clearMissCache(store);
                await store.save();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已清除 $cleared 条未命中缓存，正在重新刮削')),
                );
                _scrapeAll(_groups);
              },
              child: const Text('重新刮削'),
            ),
          ],
        ),
        if (_tmdbTestResult != null) ...[
          const SizedBox(height: 10),
          Text(
            _tmdbTestResult!,
            style: TextStyle(
              color: _tmdbTestResult!.startsWith('连接成功')
                  ? Colors.greenAccent
                  : Colors.orangeAccent,
            ),
          ),
        ],
        const SizedBox(height: 28),
        const Text(
          '快捷键',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          '空格 播放/暂停 · ←/→ 快退/快进 10 秒 · ↑/↓ 音量 · F 全屏 · Esc 退出全屏/返回',
          style: TextStyle(color: Colors.white60),
        ),
        const SizedBox(height: 28),
        const Text(
          '关于',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          '影库 0.3.1。只播放你自己本地、NAS 与网盘账号里的文件。百度网盘为官方授权版（专属目录）；SMB、其他网盘、Emby/Jellyfin/Plex 直连排在后续版本。',
          style: TextStyle(color: Colors.white60),
        ),
      ],
    );
  }
}
