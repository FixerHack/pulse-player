import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/settings.dart';
import '../data/library.dart';
import '../services.dart';
import 'audio_panel.dart';
import 'nav.dart';
import 'theme.dart';
import 'widgets/common.dart';

class _Entry {
  _Entry(this.icon, this.title, this.subtitle, this.run, {this.cover, this.kind = ''});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback run;
  final String? cover;
  final String kind;
}

/// Командна палітра Ctrl+K: дії, треки, альбоми, виконавці, плейлисти.
Future<void> showCommandPalette(BuildContext context) => showGeneralDialog(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'palette',
  barrierColor: Colors.black.withValues(alpha: 0.45),
  transitionDuration: const Duration(milliseconds: 140),
  transitionBuilder: (_, a, _, child) => FadeTransition(
    opacity: a,
    child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: child),
  ),
  pageBuilder: (ctx, _, _) => _Palette(rootContext: context),
);

class _Palette extends StatefulWidget {
  const _Palette({required this.rootContext});
  final BuildContext rootContext;

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  final _q = TextEditingController();
  final _scroll = ScrollController();
  int _sel = 0;

  List<_Entry> get _actions {
    final p = app.player;
    final nav = app.nav;
    final root = widget.rootContext;
    return [
      _Entry(
        p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        p.playing ? 'Пауза' : 'Відтворити',
        'Пробіл',
        p.playPause,
        kind: 'Дія',
      ),
      _Entry(Icons.skip_next_rounded, 'Наступний трек', 'Ctrl+→', p.next, kind: 'Дія'),
      _Entry(Icons.skip_previous_rounded, 'Попередній трек', 'Ctrl+←', p.previous, kind: 'Дія'),
      _Entry(
        Icons.shuffle_rounded,
        p.shuffle ? 'Вимкнути перемішування' : 'Увімкнути перемішування',
        'Ctrl+S',
        p.toggleShuffle,
        kind: 'Дія',
      ),
      _Entry(Icons.repeat_rounded, 'Змінити режим повтору', 'Ctrl+R', p.cycleRepeat, kind: 'Дія'),
      _Entry(
        Icons.shuffle_on_rounded,
        'Перемішати всю бібліотеку',
        '',
        () => p.playSongs(app.library.songs.map((s) => s.id).toList(), shuffled: true),
        kind: 'Дія',
      ),
      _Entry(Icons.tune_rounded, 'Звук і еквалайзер', '', () => showAudioPanel(root), kind: 'Дія'),
      _Entry(
        Icons.bedtime_outlined,
        'Таймер сну на 30 хв',
        '',
        () => p.setSleepTimer(const Duration(minutes: 30)),
        kind: 'Дія',
      ),
      _Entry(
        Icons.picture_in_picture_alt_rounded,
        'Міні-плеєр',
        'Ctrl+M',
        () => app.system.setMiniMode(true),
        kind: 'Дія',
      ),
      _Entry(
        Icons.lyrics_outlined,
        'Текст пісні',
        'Ctrl+L',
        () => nav.setNowPlaying(true, tab: NowPlayingTab.lyrics),
        kind: 'Дія',
      ),
      _Entry(Icons.queue_music_rounded, 'Черга', 'Ctrl+Q', nav.toggleQueue, kind: 'Дія'),
      _Entry(Icons.home_rounded, 'Головна', '', () => nav.go(const HomeRoute()), kind: 'Перейти'),
      _Entry(Icons.music_note_rounded, 'Треки', '', () => nav.go(const TracksRoute()), kind: 'Перейти'),
      _Entry(Icons.album_rounded, 'Альбоми', '', () => nav.go(const AlbumsRoute()), kind: 'Перейти'),
      _Entry(Icons.person_rounded, 'Виконавці', '', () => nav.go(const ArtistsRoute()), kind: 'Перейти'),
      _Entry(Icons.favorite_rounded, 'Улюблені', '', () => nav.go(const LikedRoute()), kind: 'Перейти'),
      _Entry(
        Icons.download_rounded,
        'Завантаження',
        '',
        () => nav.go(const DownloadsRoute()),
        kind: 'Перейти',
      ),
      _Entry(Icons.insights_rounded, 'Статистика', '', () => nav.go(const StatsRoute()), kind: 'Перейти'),
      _Entry(
        Icons.content_copy_rounded,
        'Знайти дублікати',
        '',
        () => nav.go(const DuplicatesRoute()),
        kind: 'Перейти',
      ),
      _Entry(
        Icons.settings_outlined,
        'Налаштування',
        '',
        () => nav.go(const SettingsRoute()),
        kind: 'Перейти',
      ),
      _Entry(
        Icons.dark_mode_outlined,
        'Темна тема',
        '',
        () => app.settings.update((s) => s.themeMode = AppThemeMode.dark),
        kind: 'Дія',
      ),
      _Entry(
        Icons.light_mode_outlined,
        'Світла тема',
        '',
        () => app.settings.update((s) => s.themeMode = AppThemeMode.light),
        kind: 'Дія',
      ),
    ];
  }

  List<_Entry> _results() {
    final words = _q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool match(String s) => words.every(s.toLowerCase().contains);
    final lib = app.library;
    if (words.isEmpty) return _actions;
    final out = <_Entry>[
      ..._actions.where((a) => match(a.title)),
      for (final pl in lib.smartPlaylists.where((p) => match(p.name)))
        _Entry(
          Icons.auto_awesome_rounded,
          pl.name,
          'Розумний плейлист',
          () => app.nav.go(SmartPlaylistRoute(pl.id)),
          kind: 'Плейлист',
        ),
      for (final pl in lib.playlists.where((p) => match(p.name)))
        _Entry(
          Icons.queue_music_rounded,
          pl.name,
          'Плейлист',
          () => app.nav.go(PlaylistRoute(pl.id)),
          kind: 'Плейлист',
        ),
      for (final a in lib.artists.where((a) => a.name.isNotEmpty && match(a.name)).take(5))
        _Entry(
          Icons.person_rounded,
          a.name,
          'Виконавець',
          () => app.nav.go(ArtistRoute(a.name)),
          cover: a.coverFile,
          kind: 'Виконавець',
        ),
      for (final a in lib.albums.where((a) => match('${a.name} ${a.artist}')).take(5))
        _Entry(
          Icons.album_rounded,
          a.name,
          a.artist,
          () => app.nav.go(AlbumRoute(a.key)),
          cover: a.coverFile,
          kind: 'Альбом',
        ),
      for (final s in lib.songs.where((s) => match('${s.title} ${s.artist} ${s.album}')).take(30))
        _Entry(
          Icons.music_note_rounded,
          s.title,
          displayArtist(s),
          () => app.player.playSongs([s.id]),
          cover: s.coverFile,
          kind: 'Трек',
        ),
    ];
    return out;
  }

  void _run(_Entry e) {
    Navigator.pop(context);
    e.run();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final results = _results();
    if (_sel >= results.length) _sel = results.isEmpty ? 0 : results.length - 1;
    return Align(
      alignment: const Alignment(0, -0.55),
      child: Material(
        color: c.surface,
        elevation: 24,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 620,
          height: 460,
          child: Column(
            children: [
              Focus(
                onKeyEvent: (_, e) {
                  if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                  if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                    setState(() => _sel = (_sel + 1).clamp(0, results.length - 1));
                    _scroll.animateTo(
                      (_sel * 52.0 - 150).clamp(0, double.infinity),
                      duration: const Duration(milliseconds: 80),
                      curve: Curves.easeOut,
                    );
                    return KeyEventResult.handled;
                  }
                  if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                    setState(() => _sel = (_sel - 1).clamp(0, results.length - 1));
                    _scroll.animateTo(
                      (_sel * 52.0 - 150).clamp(0, double.infinity),
                      duration: const Duration(milliseconds: 80),
                      curve: Curves.easeOut,
                    );
                    return KeyEventResult.handled;
                  }
                  if (e.logicalKey == LogicalKeyboardKey.enter && results.isNotEmpty) {
                    _run(results[_sel]);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: _q,
                  autofocus: true,
                  onChanged: (_) => setState(() => _sel = 0),
                  style: TextStyle(fontSize: 16, color: c.text),
                  decoration: InputDecoration(
                    hintText: 'Що зробити або що послухати?',
                    filled: false,
                    border: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                    prefixIcon: Icon(Icons.search_rounded, color: c.text3),
                  ),
                ),
              ),
              Divider(height: 1, color: c.border),
              Expanded(
                child: results.isEmpty
                    ? Center(
                        child: Text('Нічого не знайдено', style: TextStyle(color: c.text3)),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.all(8),
                        itemCount: results.length,
                        itemExtent: 52,
                        itemBuilder: (context, i) {
                          final e = results[i];
                          final sel = i == _sel;
                          return MouseRegion(
                            onEnter: (_) => setState(() => _sel = i),
                            child: GestureDetector(
                              onTap: () => _run(e),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: sel ? c.accent.withValues(alpha: 0.16) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    if (e.cover != null || e.kind == 'Трек' || e.kind == 'Альбом')
                                      Cover(
                                        e.cover,
                                        size: 34,
                                        radius: e.kind == 'Виконавець' ? 17 : 5,
                                        seed: e.title,
                                      )
                                    else
                                      SizedBox(
                                        width: 34,
                                        child: Icon(e.icon, size: 20, color: sel ? c.accent : c.text2),
                                      ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            e.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 14, color: c.text),
                                          ),
                                          if (e.subtitle.isNotEmpty && e.kind != 'Дія' && e.kind != 'Перейти')
                                            Text(
                                              e.subtitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 12, color: c.text2),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (e.kind == 'Дія' && e.subtitle.isNotEmpty)
                                      Text(e.subtitle, style: TextStyle(fontSize: 12, color: c.text3)),
                                    const SizedBox(width: 10),
                                    Text(e.kind, style: TextStyle(fontSize: 11, color: c.text3)),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
