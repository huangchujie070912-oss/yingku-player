import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import 'models.dart';
import 'store.dart';

String fmtDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// 打开失败时重新解析播放地址（如百度 dlink 过期后重新换取）。
typedef ResolveRetry =
    Future<({MediaItem item, Map<String, String>? headers})?> Function();

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.item,
    required this.store,
    this.httpHeaders,
    this.onResolveRetry,
  });

  final MediaItem item;
  final Store store;
  final Map<String, String>? httpHeaders;
  final ResolveRetry? onResolveRetry;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  final _focus = FocusNode();
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<String>? _errSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<double>? _bufferingPctSub;
  StreamSubscription<Duration>? _durationSub;
  Timer? _loadTimeout;
  late MediaItem _item;
  Map<String, String>? _headers;
  bool _loading = true;
  bool _buffering = false;
  double _bufferingPct = 0;
  String? _errorText;
  bool _autoRetried = false;
  bool _opened = false; // 已拿到时长，视为打开成功
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);
  bool _showControls = true;
  Timer? _hideTimer;
  double _rate = 1.0;
  double _volume = 100;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    _item = widget.item;
    _headers = widget.httpHeaders;
    _player = Player(
      configuration: const PlayerConfiguration(
        logLevel: MPVLogLevel.warn,
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    _controller = VideoController(_player);
    _posSub = _player.stream.position.listen(_onPosition);
    _errSub = _player.stream.error.listen(_onPlayerError);
    _bufferingSub = _player.stream.buffering.listen((b) {
      if (mounted) setState(() => _buffering = b);
    });
    _bufferingPctSub = _player.stream.bufferingPercentage.listen((v) {
      if (mounted) setState(() => _bufferingPct = v);
    });
    _durationSub = _player.stream.duration.listen((d) {
      if (d > Duration.zero && mounted) {
        _opened = true;
        _loadTimeout?.cancel();
        setState(() {
          _loading = false;
          _errorText = null;
        });
      }
    });
    _open();
  }

  Future<void> _open() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _errorText = null;
        _opened = false;
      });
    }
    // 百度 dlink 要求 User-Agent 恰为 pan.baidu.com。media_kit 的
    // httpHeaders 走 http-header-fields，重定向后不保证保留；
    // 直接设 mpv 的 user-agent 属性更稳（重定向全程生效）。
    final ua = _headers?['User-Agent'];
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        if (ua != null && ua.isNotEmpty) {
          await platform.setProperty('user-agent', ua);
        }
        await platform.setProperty('network-timeout', '30');
      }
    } catch (_) {
      // 属性设置失败不阻塞打开，httpHeaders 仍会传给 Media。
    }
    _loadTimeout?.cancel();
    _loadTimeout = Timer(const Duration(seconds: 25), () {
      if (!_opened && mounted) {
        _failOrRetry('加载超时：25 秒还没拿到影片信息，可能是网盘限速或链接失效');
      }
    });
    try {
      await _player.open(
        Media(_item.playUri, httpHeaders: _headers),
        play: true,
      );
    } catch (e) {
      _failOrRetry('打开失败：$e');
      return;
    }
    final saved = widget.store.progress[_item.id];
    if (saved != null && !saved.finished && saved.positionMs > 5000) {
      // 等时长就绪后跳转到上次进度
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
      if (_opened) {
        await _player.seek(Duration(milliseconds: saved.positionMs));
      }
    }
    final sub = _item.subtitleUri;
    if (sub != null && sub.isNotEmpty) {
      try {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(sub, title: '外挂字幕', language: 'zh'),
        );
      } catch (_) {
        // 字幕加载失败不阻塞播放
      }
    }
  }

  void _onPlayerError(String error) {
    if (_opened) return; // 已在播的非致命错误不打断
    _failOrRetry(_friendlyError(error));
  }

  String _friendlyError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('403')) {
      return '百度网盘拒绝访问（403）：链接可能已过期或请求头不被接受，已尝试重新换取链接';
    }
    if (lower.contains('404')) return '文件不存在（404）：可能已被移动或删除，请重新扫描媒体库';
    if (lower.contains('timed out') || lower.contains('timeout')) {
      return '连接超时：网盘限速或网络不稳，请稍后重试';
    }
    if (lower.contains('tls') ||
        lower.contains('ssl') ||
        lower.contains('certificate')) {
      return '安全连接失败（TLS）：请检查系统时间与网络代理';
    }
    if (lower.contains('failed to open') || lower.contains('no such file')) {
      return '无法打开该文件：链接失效或格式不受支持';
    }
    return '播放失败：$raw';
  }

  /// 打开失败先自动重试一次（重新解析地址），再不行把错误显示出来。
  Future<void> _failOrRetry(String message) async {
    if (_opened || !mounted) return;
    if (!_autoRetried) {
      _autoRetried = true;
      final resolved = await _resolveFresh();
      if (resolved != null && mounted) {
        _item = resolved.item;
        _headers = resolved.headers;
        await _open();
        return;
      }
    }
    _loadTimeout?.cancel();
    if (mounted) {
      setState(() {
        _loading = false;
        _errorText = message;
      });
    }
  }

  Future<({MediaItem item, Map<String, String>? headers})?>
  _resolveFresh() async {
    final resolver = widget.onResolveRetry;
    if (resolver == null) return null;
    try {
      return await resolver();
    } catch (_) {
      return null;
    }
  }

  Future<void> _manualRetry() async {
    _autoRetried = false;
    final resolved = await _resolveFresh();
    if (resolved != null) {
      _item = resolved.item;
      _headers = resolved.headers;
    }
    await _open();
  }

  void _onPosition(Duration pos) {
    final now = DateTime.now();
    if (now.difference(_lastSave).inSeconds < 5) return;
    _lastSave = now;
    _saveProgress(pos);
  }

  void _saveProgress(Duration pos) {
    final dur = _player.state.duration;
    widget.store.upsertProgress(
      PlayProgress(
        mediaId: _item.id,
        positionMs: pos.inMilliseconds,
        durationMs: dur.inMilliseconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        title: _item.displayTitle,
        playUri: _item.progressUri,
        subtitleUri: _item.progressSubtitleUri,
        posterUrl: _item.posterUrl,
        isRemote: _item.isRemote,
        sourceId: _item.sourceId,
      ),
    );
    widget.store.save();
  }

  @override
  void dispose() {
    _saveProgress(_player.state.position);
    _posSub?.cancel();
    _errSub?.cancel();
    _bufferingSub?.cancel();
    _bufferingPctSub?.cancel();
    _durationSub?.cancel();
    _loadTimeout?.cancel();
    _hideTimer?.cancel();
    _focus.dispose();
    _player.dispose();
    if (_fullscreen) windowManager.setFullScreen(false);
    super.dispose();
  }

  void _pokeControls() {
    setState(() => _showControls = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _player.state.playing) {
        setState(() => _showControls = false);
      }
    });
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    if (mounted) setState(() {});
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _player.seek(_player.state.position + const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _player.seek(_player.state.position - const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(_volume + 5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume - 5);
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape) {
      if (_fullscreen) {
        _toggleFullscreen();
      } else {
        Navigator.of(context).maybePop();
      }
    } else {
      return KeyEventResult.ignored;
    }
    _pokeControls();
    return KeyEventResult.handled;
  }

  void _setVolume(double v) {
    _volume = v.clamp(0, 100);
    _player.setVolume(_volume);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _pokeControls(),
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: () {
                    _player.playOrPause();
                    _pokeControls();
                  },
                  onDoubleTap: _toggleFullscreen,
                  child: Video(
                    controller: _controller,
                    controls: NoVideoControls,
                  ),
                ),
              ),
              if (_loading || _buffering) _buildLoadingOverlay(),
              if (_errorText != null) _buildErrorOverlay(),
              if (_showControls) _buildControls(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingOverlay() {
    final pct = _bufferingPct.clamp(0, 100).toStringAsFixed(0);
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Color(0xFFE8B34B)),
              const SizedBox(height: 16),
              Text(
                _loading ? '正在加载影片…（网盘大文件可能要等一会儿）' : '缓冲中 $pct%',
                style: const TextStyle(color: Colors.white70, fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay() {
    return Positioned.fill(
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A20),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: Colors.redAccent,
                size: 44,
              ),
              const SizedBox(height: 14),
              Text(
                _errorText!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              const SizedBox(height: 8),
              const Text(
                '非超级会员播百度网盘大文件会被限速，卡住时可稍后再试。',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('返回'),
                  ),
                  const SizedBox(width: 14),
                  FilledButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text('重新尝试'),
                    onPressed: _manualRetry,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    return Positioned.fill(
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black87, Colors.transparent],
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: Text(
                    _item.displayTitle,
                    style: const TextStyle(color: Colors.white, fontSize: 17),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black87, Colors.transparent],
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildProgressBar(),
                Row(
                  children: [
                    StreamBuilder<bool>(
                      stream: _player.stream.playing,
                      builder: (context, snap) => IconButton(
                        icon: Icon(
                          (snap.data ?? false) ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                          size: 30,
                        ),
                        onPressed: () => _player.playOrPause(),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.replay_10, color: Colors.white),
                      onPressed: () => _player.seek(
                        _player.state.position - const Duration(seconds: 10),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.forward_10, color: Colors.white),
                      onPressed: () => _player.seek(
                        _player.state.position + const Duration(seconds: 10),
                      ),
                    ),
                    const Icon(Icons.volume_up, color: Colors.white, size: 20),
                    SizedBox(
                      width: 110,
                      child: Slider(
                        value: _volume,
                        min: 0,
                        max: 100,
                        onChanged: _setVolume,
                      ),
                    ),
                    const Spacer(),
                    _rateMenu(),
                    _trackMenu(
                      icon: Icons.audiotrack,
                      tooltip: '音轨',
                      builder: _audioTrackItems,
                    ),
                    _trackMenu(
                      icon: Icons.subtitles,
                      tooltip: '字幕',
                      builder: _subtitleTrackItems,
                    ),
                    IconButton(
                      icon: Icon(
                        _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                        color: Colors.white,
                      ),
                      tooltip: '全屏 (F)',
                      onPressed: _toggleFullscreen,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBar() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = _player.state.duration;
        final maxMs = dur.inMilliseconds > 0
            ? dur.inMilliseconds.toDouble()
            : 1.0;
        return Row(
          children: [
            Text(
              fmtDuration(pos),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            Expanded(
              child: Slider(
                value: pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble(),
                min: 0,
                max: maxMs,
                onChanged: (v) =>
                    _player.seek(Duration(milliseconds: v.toInt())),
              ),
            ),
            Text(
              fmtDuration(dur),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        );
      },
    );
  }

  Widget _rateMenu() {
    const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    return PopupMenuButton<double>(
      tooltip: '倍速',
      initialValue: _rate,
      onSelected: (r) {
        _rate = r;
        _player.setRate(r);
        setState(() {});
      },
      itemBuilder: (context) => rates
          .map((r) => PopupMenuItem(value: r, child: Text('${r}x')))
          .toList(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          '${_rate}x',
          style: const TextStyle(color: Colors.white, fontSize: 15),
        ),
      ),
    );
  }

  Widget _trackMenu({
    required IconData icon,
    required String tooltip,
    required List<PopupMenuEntry<int>> Function() builder,
  }) {
    return PopupMenuButton<int>(
      tooltip: tooltip,
      icon: Icon(icon, color: Colors.white),
      itemBuilder: (context) => builder(),
    );
  }

  List<PopupMenuEntry<int>> _audioTrackItems() {
    final tracks = _player.state.tracks.audio;
    if (tracks.isEmpty) {
      return [const PopupMenuItem(value: -1, child: Text('无可用音轨'))];
    }
    return [
      for (var i = 0; i < tracks.length; i++)
        PopupMenuItem(
          value: i,
          onTap: () => _player.setAudioTrack(tracks[i]),
          child: Text(_trackLabel(tracks[i].title, tracks[i].language, i)),
        ),
    ];
  }

  List<PopupMenuEntry<int>> _subtitleTrackItems() {
    final tracks = _player.state.tracks.subtitle;
    return [
      PopupMenuItem(
        value: -2,
        onTap: () => _player.setSubtitleTrack(SubtitleTrack.no()),
        child: const Text('关闭字幕'),
      ),
      PopupMenuItem(
        value: -3,
        onTap: () => _player.setSubtitleTrack(SubtitleTrack.auto()),
        child: const Text('自动'),
      ),
      for (var i = 0; i < tracks.length; i++)
        PopupMenuItem(
          value: i,
          onTap: () => _player.setSubtitleTrack(tracks[i]),
          child: Text(_trackLabel(tracks[i].title, tracks[i].language, i)),
        ),
    ];
  }

  String _trackLabel(String? title, String? language, int index) {
    final parts = [title, language].where((e) => e != null && e.isNotEmpty);
    return parts.isEmpty ? '轨道 ${index + 1}' : parts.join(' · ');
  }
}
