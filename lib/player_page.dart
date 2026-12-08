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

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.item,
    required this.store,
    this.httpHeaders,
  });

  final MediaItem item;
  final Store store;
  final Map<String, String>? httpHeaders;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  final _focus = FocusNode();
  StreamSubscription<Duration>? _posSub;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);
  bool _showControls = true;
  Timer? _hideTimer;
  double _rate = 1.0;
  double _volume = 100;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _open();
    _posSub = _player.stream.position.listen(_onPosition);
  }

  Future<void> _open() async {
    final saved = widget.store.progress[widget.item.id];
    await _player.open(
      Media(widget.item.playUri, httpHeaders: widget.httpHeaders),
      play: true,
    );
    if (saved != null && !saved.finished && saved.positionMs > 5000) {
      // 等时长就绪后跳转到上次进度
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10), onTimeout: () => Duration.zero);
      await _player.seek(Duration(milliseconds: saved.positionMs));
    }
    final sub = widget.item.subtitleUri;
    if (sub != null && sub.isNotEmpty) {
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(sub, title: '外挂字幕', language: 'zh'),
      );
    }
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
        mediaId: widget.item.id,
        positionMs: pos.inMilliseconds,
        durationMs: dur.inMilliseconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        title: widget.item.displayTitle,
        playUri: widget.item.progressUri,
        subtitleUri: widget.item.progressSubtitleUri,
        posterUrl: widget.item.posterUrl,
        isRemote: widget.item.isRemote,
        sourceId: widget.item.sourceId,
      ),
    );
    widget.store.save();
  }

  @override
  void dispose() {
    _saveProgress(_player.state.position);
    _posSub?.cancel();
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
              if (_showControls) _buildControls(context),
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
                    widget.item.displayTitle,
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
