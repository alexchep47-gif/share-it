import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/file_types.dart';
import 'formats.dart';
import 'viewer_common.dart';

/// Sous-titres placés à côté de la vidéo (même nom, .srt ou .vtt).
File? siblingSubtitles(File video) {
  final path = video.path;
  final dot = path.lastIndexOf('.');
  final stem = dot > 0 ? path.substring(0, dot) : path;
  for (final ext in const ['srt', 'vtt', 'SRT', 'VTT', 'fr.srt', 'fre.srt', 'fra.srt']) {
    final f = File('$stem.$ext');
    if (f.existsSync()) return f;
  }
  return null;
}

String _fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Lecteur vidéo / audio intégré.
class MediaView extends StatefulWidget {
  const MediaView({super.key, required this.file, required this.audio, required this.fallbackActions});
  final File file;
  final bool audio;
  final List<Widget> fallbackActions;

  @override
  State<MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<MediaView> {
  late final VideoPlayerController _c;
  bool _ready = false, _error = false, _captions = true;
  File? _subs;

  @override
  void initState() {
    super.initState();
    _subs = widget.audio ? null : siblingSubtitles(widget.file);
    final subs = _subs;
    _c = VideoPlayerController.file(
      widget.file,
      closedCaptionFile: subs?.readAsBytes().then((b) {
        final text = decodeText(b);
        return subs.path.toLowerCase().endsWith('.vtt') ? WebVTTCaptionFile(text) : SubRipCaptionFile(text);
      }),
    );
    _c
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() => _ready = true);
          _c.play();
        })
        .catchError((Object _) {
          if (mounted) setState(() => _error = true);
        });
    _c.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_tick);
    _c.dispose();
    super.dispose();
  }

  Future<void> _speed() async {
    final v = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                title: Text(s == 1.0 ? 'Normale' : '×${s.toString().replaceAll('.', ',')}'),
                trailing: _c.value.playbackSpeed == s ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(c).pop(s),
              ),
          ],
        ),
      ),
    );
    if (v != null) await _c.setPlaybackSpeed(v);
  }

  Future<void> _fullscreen() async {
    final landscape = _c.value.aspectRatio > 1;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (landscape) {
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        pageBuilder: (_, _, _) => _FullscreenVideo(controller: _c, captions: _captions),
      ),
    );
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (_error) {
      return FileCard(
        file: widget.file,
        kind: widget.audio ? FileKind.audio : FileKind.video,
        note: 'Ce format n’est pas lu par le lecteur intégré.',
        actions: widget.fallbackActions,
      );
    }
    if (!_ready) return const Center(child: CircularProgressIndicator());
    final v = _c.value;
    return Column(
      children: [
        Expanded(
          child: Center(
            child: widget.audio
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 200,
                        height: 200,
                        decoration: BoxDecoration(color: t.colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(40)),
                        child: Icon(Icons.graphic_eq_rounded, size: 96, color: t.colorScheme.onSurface),
                      ),
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          widget.file.uri.pathSegments.last,
                          textAlign: TextAlign.center,
                          style: t.textTheme.titleLarge,
                        ),
                      ),
                    ],
                  )
                : GestureDetector(
                    onDoubleTap: _fullscreen,
                    child: AspectRatio(
                      aspectRatio: v.aspectRatio,
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          VideoPlayer(_c),
                          if (_captions && v.caption.text.isNotEmpty) ClosedCaption(text: v.caption.text),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        MediaControls(
          controller: _c,
          trailing: [
            IconButton(
              tooltip: 'Vitesse',
              onPressed: _speed,
              icon: v.playbackSpeed == 1.0 ? const Icon(Icons.speed_rounded) : Text('×${v.playbackSpeed}'.replaceAll('.', ',')),
            ),
            IconButton(
              tooltip: v.isLooping ? 'Lecture en boucle activée' : 'Lire en boucle',
              onPressed: () => _c.setLooping(!v.isLooping),
              icon: Icon(v.isLooping ? Icons.repeat_on_rounded : Icons.repeat_rounded),
            ),
            if (_subs != null)
              IconButton(
                tooltip: _captions ? 'Masquer les sous-titres' : 'Afficher les sous-titres',
                onPressed: () => setState(() => _captions = !_captions),
                icon: Icon(_captions ? Icons.subtitles_rounded : Icons.subtitles_off_rounded),
              ),
            if (!widget.audio)
              IconButton(tooltip: 'Plein écran', onPressed: _fullscreen, icon: const Icon(Icons.fullscreen_rounded)),
          ],
        ),
      ],
    );
  }
}

/// Barre de lecture : position, recul/avance de 10 s, lecture/pause.
class MediaControls extends StatelessWidget {
  const MediaControls({super.key, required this.controller, this.trailing = const [], this.dark = false});
  final VideoPlayerController controller;
  final List<Widget> trailing;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final v = controller.value;
    final pos = v.position, dur = v.duration;
    final small = t.textTheme.bodySmall?.copyWith(color: dark ? Colors.white70 : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Slider(
            value: pos.inMilliseconds.clamp(0, dur.inMilliseconds).toDouble(),
            max: dur.inMilliseconds <= 0 ? 1 : dur.inMilliseconds.toDouble(),
            onChanged: (x) => controller.seekTo(Duration(milliseconds: x.round())),
          ),
          Row(
            children: [
              Text(_fmt(pos), style: small),
              const Spacer(),
              IconButton(
                iconSize: 30,
                color: dark ? Colors.white : null,
                onPressed: () => controller.seekTo(pos - const Duration(seconds: 10)),
                icon: const Icon(Icons.replay_10_rounded),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                iconSize: 38,
                onPressed: () => v.isPlaying ? controller.pause() : controller.play(),
                icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              const SizedBox(width: 6),
              IconButton(
                iconSize: 30,
                color: dark ? Colors.white : null,
                onPressed: () => controller.seekTo(pos + const Duration(seconds: 10)),
                icon: const Icon(Icons.forward_10_rounded),
              ),
              const Spacer(),
              Text(_fmt(dur), style: small),
            ],
          ),
          if (trailing.isNotEmpty)
            IconTheme.merge(
              data: IconThemeData(color: dark ? Colors.white : null),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: trailing),
            ),
        ],
      ),
    );
  }
}

class _FullscreenVideo extends StatefulWidget {
  const _FullscreenVideo({required this.controller, required this.captions});
  final VideoPlayerController controller;
  final bool captions;

  @override
  State<_FullscreenVideo> createState() => _FullscreenVideoState();
}

class _FullscreenVideoState extends State<_FullscreenVideo> {
  bool _controls = true;

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_tick);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_tick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.controller.value;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _controls = !_controls),
        child: Stack(
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: v.aspectRatio,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    VideoPlayer(widget.controller),
                    if (widget.captions && v.caption.text.isNotEmpty) ClosedCaption(text: v.caption.text),
                  ],
                ),
              ),
            ),
            if (_controls) ...[
              Positioned(
                top: 8,
                left: 8,
                child: SafeArea(
                  child: IconButton(
                    color: Colors.white,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.fullscreen_exit_rounded),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black54,
                  child: SafeArea(top: false, child: MediaControls(controller: widget.controller, dark: true)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
