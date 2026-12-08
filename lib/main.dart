import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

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
  List<MediaItem> _items = [];
  bool _loading = false;
  String? _error;
  int _tab = 0; // 0 媒体库 1 来源 2 设置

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
        if (source.type == SourceType.local) {
          all.addAll(await scanLocalFolder(source));
        } else {
          all.addAll(await WebDavClient(source).listVideos());
        }
      } catch (e) {
        errors.add('${source.name}：$e');
      }
    }
    if (!mounted) return;
    setState(() {
      _items = all;
      _loading = false;
      _error = errors.isEmpty ? null : errors.join('\n');
    });
    _scrapeAll(all);
  }

  Future<void> _scrapeAll(List<MediaItem> items) async {
    final scraper = TmdbScraper(store);
    if (!scraper.enabled) return;
    for (final item in items) {
      await scraper.enrich(item);
      if (mounted) setState(() {});
    }
    await store.save();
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
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          item: item,
          store: store,
          httpHeaders: _headersFor(item),
        ),
      ),
    );
    if (mounted) setState(() {});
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

  Widget _buildLibrary() {
    final recent = store.recentProgress();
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
                '${_items.length} 部',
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
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: _items.isEmpty && !_loading
              ? const Center(
                  child: Text(
                    '还没有影片\n去「来源」添加本地文件夹或 WebDAV',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 16),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    if (recent.isNotEmpty) ...[
                      const Text(
                        '继续观看',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 150,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: recent.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 14),
                          itemBuilder: (context, i) => _continueCard(recent[i]),
                        ),
                      ),
                      const SizedBox(height: 28),
                      const Text(
                        '全部影片',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 190,
                            childAspectRatio: 0.62,
                            crossAxisSpacing: 16,
                            mainAxisSpacing: 16,
                          ),
                      itemCount: _items.length,
                      itemBuilder: (context, i) => _posterCard(_items[i]),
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

  Widget _posterCard(MediaItem item) {
    return InkWell(
      onTap: () => _play(item),
      borderRadius: BorderRadius.circular(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: item.posterUrl != null
                  ? Image.network(
                      item.posterUrl!,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      errorBuilder: (_, _, _) => _posterPlaceholder(item.title),
                    )
                  : _posterPlaceholder(item.title),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.displayTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
          Text(
            [
              if (item.year != null) '${item.year}',
              if (item.rating != null) '★ ${item.rating!.toStringAsFixed(1)}',
              if (item.isRemote) 'WebDAV',
            ].join(' · '),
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
          ],
        ),
        const SizedBox(height: 20),
        if (store.sources.isEmpty)
          const Text('暂无来源', style: TextStyle(color: Colors.white54)),
        for (final s in store.sources)
          Card(
            child: ListTile(
              leading: Icon(
                s.type == SourceType.local ? Icons.folder : Icons.cloud,
              ),
              title: Text(s.name),
              subtitle: Text(s.location),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: '移除来源',
                onPressed: () async {
                  store.sources.remove(s);
                  await store.save();
                  _refresh();
                },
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

  Widget _buildSettings() {
    final keyCtrl = TextEditingController(text: store.tmdbApiKey);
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
          '填入你自己的 TMDB API Key 后，媒体库会自动匹配海报、简介和评分；不填则使用占位海报。Key 只保存在本机。申请地址：themoviedb.org 设置 → API。',
          style: TextStyle(color: Colors.white60),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: keyCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'TMDB API Key',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: () async {
                store.tmdbApiKey = keyCtrl.text.trim();
                await store.save();
                if (!mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已保存，正在刮削海报')));
                _scrapeAll(_items);
              },
              child: const Text('保存'),
            ),
          ],
        ),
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
          '影库 0.1.0（第一期 MVP）。只播放你自己本地、NAS 与网盘账号里的文件。SMB、网盘授权、Emby/Jellyfin/Plex 直连排在第二期。',
          style: TextStyle(color: Colors.white60),
        ),
      ],
    );
  }
}
