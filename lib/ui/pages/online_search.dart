import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../download/downloader.dart';
import '../../online/ytmusic.dart';
import '../../services.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum OnlineSource {
  ytMusic('YouTube Music'),
  soundcloud('SoundCloud');

  const OnlineSource(this.label);
  final String label;
}

/// Пошук пісень в інтернеті з завантаженням в один клік.
class OnlineSearchView extends StatefulWidget {
  const OnlineSearchView({super.key, required this.query});
  final String query;

  @override
  State<OnlineSearchView> createState() => _OnlineSearchViewState();
}

class _OnlineSearchViewState extends State<OnlineSearchView> {
  OnlineSource _source = OnlineSource.ytMusic;
  List<OnlineTrack>? _results;
  String? _error;
  bool _loading = false;
  Timer? _debounce;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(OnlineSearchView old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  /// Не шлемо запит на кожну літеру — чекаємо паузу в наборі.
  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _search);
  }

  Future<void> _search() async {
    final q = widget.query.trim();
    if (q.length < 2) return;
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = switch (_source) {
        OnlineSource.ytMusic => await YtMusic.search(q),
        OnlineSource.soundcloud => await _searchSoundcloud(q),
      };
      if (!mounted || id != _requestId) return;
      setState(() => _results = r);
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _results = null;
        _error = e is SocketException || e is TimeoutException
            ? 'Немає з\'єднання з інтернетом'
            : 'Не вдалося виконати пошук: $e';
      });
    } finally {
      if (mounted && id == _requestId) setState(() => _loading = false);
    }
  }

  /// SoundCloud шукаємо через yt-dlp (у нього вбудована підтримка).
  Future<List<OnlineTrack>> _searchSoundcloud(String q) async {
    await app.tools.ensureYtDlp();
    final r = await Tools.runYtDlp(['-J', '--flat-playlist', '--no-warnings', 'scsearch15:$q'])
        .timeout(const Duration(seconds: 40));
    if (r.exitCode != 0) throw Exception((r.stderr as String).trim().split('\n').last);
    final entries = ((jsonDecode(r.stdout as String) as Map)['entries'] as List? ?? const [])
        .whereType<Map<String, dynamic>>();
    return [
      for (final e in entries)
        if (e['url'] is String)
          () {
            // На SoundCloud назва часто «Виконавець - Назва».
            final full = '${e['title'] ?? ''}';
            final dash = full.indexOf(' - ');
            return OnlineTrack(
              source: 'SoundCloud',
              url: e['url'] as String,
              title: dash > 0 ? full.substring(dash + 3) : full,
              artist: dash > 0 ? full.substring(0, dash) : '${e['uploader'] ?? ''}',
              durationSec: (e['duration'] as num?)?.round(),
            );
          }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 8),
          child: Row(
            children: [
              for (final s in OnlineSource.values) ...[
                _Chip(
                  label: s.label,
                  active: s == _source,
                  onTap: () {
                    if (s == _source) return;
                    setState(() {
                      _source = s;
                      _results = null;
                    });
                    _search();
                  },
                ),
                const SizedBox(width: 6),
              ],
              const Spacer(),
              if (_loading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: EdgeInsets.fromLTRB(hpad(context), 12, hpad(context), 12),
            child: Text(_error!, style: TextStyle(color: c.danger, fontSize: 13)),
          )
        else if (_results != null && _results!.isEmpty && !_loading)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: EmptyState(icon: Icons.search_off_rounded, title: 'Нічого не знайдено'),
          )
        else if (_results != null)
          ListenableBuilder(
            listenable: Listenable.merge([app.downloader, app.library]),
            builder: (context, _) => Padding(
              padding: EdgeInsets.fromLTRB(hpad(context) - 8, 0, hpad(context) - 8, 32),
              child: Column(children: [for (final t in _results!) _ResultRow(track: t)]),
            ),
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: active ? c.accent : c.surface2,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: active ? c.onAccent : c.text2,
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.track});
  final OnlineTrack track;

  /// Трек уже є в бібліотеці (завантажували з цього ж відео).
  int? _inLibrary() {
    final vid = track.id;
    for (final s in app.library.songs) {
      final src = s.source;
      if (src == null) continue;
      if (src == track.url || (vid != null && Downloader.videoIdOf(src) == vid)) return s.id;
    }
    return null;
  }

  DownloadJob? _job() {
    for (final j in app.downloader.jobs.reversed) {
      if (j.url == track.url || (track.id != null && Downloader.videoIdOf(j.url) == track.id)) return j;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final have = _inLibrary();
    final job = _job();
    Widget action;
    if (have != null) {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('У бібліотеці', style: TextStyle(fontSize: 12, color: c.accent)),
          const SizedBox(width: 4),
          IconBtn(Icons.play_arrow_rounded, tooltip: 'Грати', onTap: () => app.player.playSongs([have])),
        ],
      );
    } else if (job != null && job.isActive) {
      action = ListenableBuilder(
        listenable: job,
        builder: (context, _) => SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            value: job.status == DownloadStatus.downloading ? job.progress : null,
            color: c.accent,
          ),
        ),
      );
    } else {
      action = IconBtn(
        job?.status == DownloadStatus.failed ? Icons.refresh_rounded : Icons.download_rounded,
        tooltip: job?.status == DownloadStatus.failed
            ? 'Помилка: ${job!.error}. Спробувати ще'
            : 'Завантажити',
        onTap: () => app.downloader.addUrl(track.url, wholePlaylist: false),
      );
    }
    return HoverBox(
      onDoubleTap: have != null ? () => app.player.playSongs([have]) : null,
      builder: (context, hover) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                width: 44,
                height: 44,
                child: track.thumb == null
                    ? Cover(null, size: 44, radius: 5, seed: track.title)
                    : Image.network(
                        track.thumb!,
                        fit: BoxFit.cover,
                        cacheWidth: 132,
                        errorBuilder: (_, _, _) => Cover(null, size: 44, radius: 5, seed: track.title),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (track.artist.isNotEmpty) track.artist,
                      if (track.album.isNotEmpty) track.album,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: c.text2),
                  ),
                ],
              ),
            ),
            if (track.durationSec != null)
              SizedBox(
                width: 56,
                child: Text(
                  formatDuration(Duration(seconds: track.durationSec!)),
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 13, color: c.text2),
                ),
              ),
            const SizedBox(width: 12),
            action,
          ],
        ),
      ),
    );
  }
}
