import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/platform.dart';
import '../../core/proc.dart';
import '../../data/db.dart';
import '../../online/ytmusic.dart';
import '../../services.dart';
import '../../video/video_frames.dart';
import '../../video/video_service.dart';
import '../theme.dart';
import 'common.dart';

bool _open = false;

/// Вибір відео до треку, що грає: до п'яти варіантів з уривками із середини.
Future<void> showVideoPicker(BuildContext context) async {
  final song = app.player.current;
  if (song == null || _open) return;
  _open = true;
  try {
    await showDialog<void>(context: context, builder: (_) => _VideoPicker(song));
  } finally {
    _open = false;
  }
}

class _VideoPicker extends StatefulWidget {
  const _VideoPicker(this.song);
  final Song song;

  @override
  State<_VideoPicker> createState() => _VideoPickerState();
}

class _VideoPickerState extends State<_VideoPicker> {
  List<VideoCandidate>? _list;
  String? _note;
  String? _selected;
  final _streams = <String, (String, Map<String, String>)>{};
  String? _previewError;
  BgProcess? _proc;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _proc?.kill();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _list = null;
      _note = _previewError = null;
    });
    try {
      final (list, note) = await app.video.candidates(widget.song);
      if (!mounted) return;
      setState(() {
        _list = list;
        _note = note;
        _selected = list.firstOrNull?.id;
      });
      if (list.isEmpty) return;
      final proc = await app.video.previews(
        [for (final v in list) v.id],
        onReady: (id, url, headers) {
          if (mounted) setState(() => _streams[id] = (url, headers));
        },
        onError: (e) {
          if (mounted) setState(() => _previewError = e);
        },
      );
      mounted ? _proc = proc : proc.kill();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _list == null ? _note = VideoService.explain(e) : _previewError = VideoService.explain(e);
        _list ??= const [];
      });
    }
  }

  void _pick(String? id) {
    Navigator.pop(context);
    app.video.choose(widget.song, id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final compact = isCompact(context);
    final list = _list;
    final reason = _note ?? (list != null && list.isEmpty ? app.video.reason : null);
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 16 : 40, vertical: 24),
      child: SizedBox(
        width: 760,
        child: Padding(
          padding: EdgeInsets.all(compact ? 16 : 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Відео до «${widget.song.title}»',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
              ),
              const SizedBox(height: 6),
              Text(
                reason ?? 'Уривки взято із середини кожного відео',
                style: TextStyle(fontSize: 13, color: c.text2),
              ),
              if (_previewError != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Не всі уривки показано: $_previewError',
                  style: TextStyle(fontSize: 12, color: c.text3),
                ),
              ],
              const SizedBox(height: 16),
              if (list == null)
                const SizedBox(height: 160, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
              else if (list.isNotEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final cols = compact ? 2 : 3;
                        final w = ((box.maxWidth - 12 * (cols - 1)) / cols).floorToDouble();
                        return Wrap(
                          spacing: 12,
                          runSpacing: 14,
                          children: [for (final v in list) SizedBox(width: w, child: _tile(v))],
                        );
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (list != null && list.isNotEmpty)
                    PillButton(
                      label: 'Показувати це відео',
                      icon: Icons.check_rounded,
                      primary: true,
                      onTap: _selected == null ? null : () => _pick(_selected),
                    ),
                  if (list != null && list.isEmpty)
                    PillButton(label: 'Шукати ще раз', icon: Icons.refresh_rounded, onTap: _again),
                  PillButton(label: 'Для цього треку — обкладинка', onTap: () => _pick(null)),
                  if (app.video.enabled)
                    PillButton(
                      label: 'Вимкнути відео',
                      onTap: () {
                        Navigator.pop(context);
                        app.video.toggle();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _again() {
    app.video.retry();
    _load();
  }

  Widget _tile(VideoCandidate v) {
    final c = context.c;
    final selected = v.id == _selected;
    final s = _streams[v.id];
    // Телефон не потягне п'ять декодерів одразу — там грає лише вибране.
    final play = s != null && (!isAndroid || selected);
    final tags = [if (v.official) 'офіційний', if (v.inSync) 'збігається зі звуком'].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _selected = v.id),
      onDoubleTap: isAndroid ? null : () => _pick(v.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: selected ? c.accent : c.border, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      frameUrl(v.id, 2),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(color: c.surface2),
                    ),
                    if (play) _Snippet(key: ValueKey(s.$1), url: s.$1, headers: s.$2, seconds: v.durationSec),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            v.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, height: 1.25, color: c.text),
          ),
          const SizedBox(height: 2),
          Text(
            '${v.channel} · ${v.durationSec ~/ 60}:${(v.durationSec % 60).toString().padLeft(2, '0')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: c.text3),
          ),
          if (tags.isNotEmpty) Text(tags, style: TextStyle(fontSize: 11.5, color: c.accent)),
        ],
      ),
    );
  }
}

/// Вісім секунд із середини відео по колу, без звуку. Решта ролика не завантажується.
class _Snippet extends StatefulWidget {
  const _Snippet({super.key, required this.url, required this.headers, required this.seconds});
  final String url;
  final Map<String, String> headers;
  final int seconds;

  @override
  State<_Snippet> createState() => _SnippetState();
}

class _SnippetState extends State<_Snippet> {
  static const _length = Duration(seconds: 8);
  late final _from = Duration(seconds: widget.seconds ~/ 2);
  final _player = mk.Player(configuration: const mk.PlayerConfiguration(bufferSize: 2 * 1024 * 1024));
  late final _controller = VideoController(
    _player,
    configuration: isAndroid
        ? const VideoControllerConfiguration(vo: 'mediacodec_embed', hwdec: 'mediacodec')
        : const VideoControllerConfiguration(),
  );
  Timer? _timer;
  StreamSubscription<String>? _errors;
  int _tries = 0;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final first = _controller.waitUntilFirstFrameRendered;
      final media = mk.Media(widget.url, httpHeaders: widget.headers, start: _from);
      _errors = _player.stream.error.listen((e) {
        if (_shown || !e.contains('Failed to open') || ++_tries > 3) return;
        // Свіже посилання YouTube інколи запрацьовує лише за кілька секунд.
        Future<void>.delayed(Duration(seconds: 2 * _tries), () {
          if (mounted) _player.open(media);
        });
      });
      await _player.setVolume(0);
      await _player.open(media);
      await first.timeout(const Duration(seconds: 30));
      if (!mounted) return;
      setState(() => _shown = true);
      _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (_player.state.position >= _from + _length || _player.state.completed) _player.seek(_from);
      });
    } catch (_) {
      // Лишається кадр із середини.
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _errors?.cancel();
    // Текстуру звільняємо, коли віджет уже зник з екрана.
    WidgetsBinding.instance.addPostFrameCallback((_) => _player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: _shown ? 1 : 0,
    child: Video(controller: _controller, controls: NoVideoControls, wakelock: false, fit: BoxFit.cover),
  );
}
