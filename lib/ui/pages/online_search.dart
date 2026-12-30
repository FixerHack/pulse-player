import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../download/downloader.dart';
import '../../online/finder.dart';
import '../../online/match.dart';
import '../../online/ytmusic.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum OnlineSource {
  ytMusic('YouTube Music'),
  youtube('YouTube'),
  soundcloud('SoundCloud');

  const OnlineSource(this.label);
  final String label;

  Future<List<OnlineTrack>> search(String q) async {
    if (this == OnlineSource.ytMusic) return YtMusic.search(q);
    // SoundCloud і звичайний YouTube шукаємо через yt-dlp.
    await app.tools.ensureYtDlp();
    return this == OnlineSource.soundcloud ? OnlineFinder.soundcloud(q) : OnlineFinder.youtube(q, limit: 15);
  }
}

/// Чи є вже такий трек у бібліотеці: за посиланням або за назвою, виконавцем і тривалістю.
int? ownedId(OnlineTrack t) =>
    app.library.idBySource(t.url) ?? app.library.findSame(t.title, t.artist, t.durationSec)?.id;

bool isOwned(OnlineTrack t) => ownedId(t) != null || (app.downloader.jobFor(t.url)?.isActive ?? false);

class _Found {
  List<OnlineTrack>? tracks;
  String? error;
  bool loading = true;
}

/// Пошук пісень в інтернеті з завантаженням в один дотик.
class OnlineSearchView extends StatefulWidget {
  const OnlineSearchView({super.key, required this.query});
  final String query;

  @override
  State<OnlineSearchView> createState() => _OnlineSearchViewState();
}

class _OnlineSearchViewState extends State<OnlineSearchView> {
  /// null — усі джерела одразу.
  OnlineSource? _source;
  Timer? _debounce;

  /// Результати для поточного запиту: перемикання джерел не шукає вдруге.
  final _found = <OnlineSource, _Found>{};
  String _query = '';

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(OnlineSearchView old) {
    super.didUpdateWidget(old);
    if (old.query.trim() != widget.query.trim()) _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  /// Не шлемо запит на кожну літеру — чекаємо паузу в наборі.
  void _schedule() {
    _debounce?.cancel();
    // Результати попереднього запиту більше не показуємо — одразу видно, що шукаємо нове.
    _found.clear();
    _query = '';
    final q = widget.query.trim();
    if (q.length < 2) return;
    for (final s in _wanted) {
      _found[s] = _Found();
    }
    _debounce = Timer(const Duration(milliseconds: 500), () {
      _query = q;
      _found.clear();
      _load();
    });
  }

  List<OnlineSource> get _wanted =>
      _source == null ? const [OnlineSource.ytMusic, OnlineSource.soundcloud] : [_source!];

  void _load({bool retry = false}) {
    if (_query.isEmpty) return;
    for (final s in _wanted) {
      final have = _found[s];
      if (have != null && !(retry && have.error != null)) continue;
      _search(s, _found[s] = _Found());
    }
    setState(() {});
  }

  Future<void> _search(OnlineSource s, _Found f) async {
    try {
      f.tracks = await s.search(_query);
    } catch (e) {
      f.error = e is SocketException || e is TimeoutException
          ? 'Немає з\'єднання з інтернетом'
          : 'Не вдалося виконати пошук: $e';
    }
    f.loading = false;
    // Поки чекали, запит міг змінитися — тоді цей результат уже нікому не потрібен.
    if (mounted && identical(_found[s], f)) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 8),
          child: Row(
            children: [
              for (final s in <OnlineSource?>[null, ...OnlineSource.values])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoicePill(
                    label: s?.label ?? 'Усі',
                    active: s == _source,
                    onTap: () {
                      _source = s;
                      _load();
                      setState(() {});
                    },
                  ),
                ),
            ],
          ),
        ),
        for (final s in _wanted)
          if (_found[s] case final f?) ..._section(context, s, f),
        const SizedBox(height: 24),
      ],
    );
  }

  List<Widget> _section(BuildContext context, OnlineSource s, _Found f) {
    final c = context.c;
    final all = _source == null;
    final tracks = f.tracks ?? const <OnlineTrack>[];
    final shown = all ? tracks.take(8).toList() : tracks;
    return [
      if (all)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 10, hpad(context), 4),
          child: Text(
            s.label,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text),
          ),
        ),
      if (f.loading)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 14, hpad(context), 14),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
          ),
        )
      else if (f.error != null)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(f.error!, style: TextStyle(color: c.danger, fontSize: 13)),
              const SizedBox(height: 8),
              PillButton(
                label: 'Спробувати ще',
                icon: Icons.refresh_rounded,
                onTap: () => _load(retry: true),
              ),
            ],
          ),
        )
      else if (tracks.isEmpty)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 8),
          child: Text('Нічого не знайдено', style: TextStyle(color: c.text3, fontSize: 13)),
        )
      else
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
          child: Column(
            children: [for (final t in shown) OnlineTrackRow(key: ValueKey(t.url), track: t)],
          ),
        ),
      if (all && tracks.length > shown.length)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 4, hpad(context), 8),
          child: PillButton(label: 'Більше з ${s.label}', onTap: () => setState(() => _source = s)),
        ),
    ];
  }
}

/// Перемикач-«пігулка» (джерело пошуку, розділ профілю).
class ChoicePill extends StatelessWidget {
  const ChoicePill({super.key, required this.label, required this.active, required this.onTap});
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
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: isCompact(context) ? 9 : 7),
          decoration: BoxDecoration(
            color: active ? c.accent : c.surface2,
            borderRadius: BorderRadius.circular(18),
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

/// Знайдений в інтернеті трек: завантажити, стежити за прогресом або грати, якщо він уже є.
class OnlineTrackRow extends StatelessWidget {
  const OnlineTrackRow({super.key, required this.track, this.artistLink = true});
  final OnlineTrack track;

  /// Дотик до виконавця відкриває його профіль.
  final bool artistLink;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.downloader, app.library]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final c = context.c;
    final have = ownedId(track);
    final job = app.downloader.jobFor(track.url);
    final active = job != null && job.isActive;
    final failed = job?.status == DownloadStatus.failed;
    void download() => app.downloader.addTrack(track);
    void play() => app.player.playSongs([have!], shuffled: false);

    final Widget action;
    if (have != null) {
      action = IconBtn(
        Icons.play_arrow_rounded,
        size: 24,
        box: 40,
        color: c.accent,
        tooltip: 'Уже в бібліотеці — грати',
        onTap: play,
      );
    } else if (active) {
      action = ListenableBuilder(
        listenable: job,
        builder: (context, _) => SizedBox(
          width: 40,
          height: 40,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              value: job.status == DownloadStatus.downloading ? job.progress : null,
              color: c.accent,
            ),
          ),
        ),
      );
    } else {
      action = IconBtn(
        failed ? Icons.refresh_rounded : Icons.download_rounded,
        size: 22,
        box: 40,
        tooltip: failed ? 'Помилка: ${job!.error}. Спробувати ще' : 'Завантажити',
        onTap: download,
      );
    }
    final compact = isCompact(context);
    return HoverBox(
      // Телефон: увесь рядок — кнопка. На комп'ютері — подвійний клік.
      onTap: !compact || active ? null : (have != null ? play : download),
      onDoubleTap: compact || active ? null : (have != null ? play : download),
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
                        YtMusic.hiRes(track.thumb!, 132),
                        fit: BoxFit.cover,
                        cacheHeight: 132,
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
                  GestureDetector(
                    onTap: !artistLink || track.artist.isEmpty
                        ? null
                        : () => app.nav.go(ArtistRoute(firstArtist(track.artist))),
                    child: Text(
                      [
                        if (track.artist.isNotEmpty) track.artist,
                        if (track.album.isNotEmpty) track.album,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: failed ? c.danger : c.text2),
                    ),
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
            const SizedBox(width: 6),
            action,
          ],
        ),
      ),
    );
  }
}
