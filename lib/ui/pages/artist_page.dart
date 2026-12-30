import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../online/match.dart';
import '../../online/ytmusic.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_list.dart';
import 'library_pages.dart';
import 'online_search.dart';

/// Відкриває профіль виконавця; якщо в треку їх кілька — спершу питає, чий.
void openArtist(BuildContext context, String artist, [Offset position = Offset.zero]) {
  final names = splitArtists(artist);
  if (names.length < 2) {
    app.nav.go(ArtistRoute(artist));
    return;
  }
  showActions(context, position, [
    for (final n in names) MenuAction(Icons.person_outline_rounded, n, () => app.nav.go(ArtistRoute(n))),
  ]);
}

enum _Tab { mine, missing, all, albums, related }

/// Профіль виконавця: фото, біографія, статистика прослуховувань, треки з бібліотеки
/// і те, чого в ній ще немає (популярне, альбоми, схожі виконавці з YouTube Music).
class ArtistPage extends StatefulWidget {
  const ArtistPage({super.key, required this.name});
  final String name;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  /// Початкову вкладку обираємо один раз: перший завантажений трек не має її перемикати.
  late _Tab _tab = _songs.isEmpty ? _Tab.missing : _Tab.mine;
  ArtistInfo? _info;

  /// Чого немає в бібліотеці. Рахуємо раз, а не після кожного завантаження:
  /// інакше рядки зникали б просто з-під пальця.
  List<OnlineTrack> _missing = const [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _failed = false;
  bool _bioOpen = false;
  int _listenedMs = 0;

  @override
  void initState() {
    super.initState();
    _tab;
    _loadStats();
    _loadInfo();
  }

  List<Song> get _songs => app.library.findArtist(widget.name)?.songs ?? const [];

  Future<void> _loadStats() async {
    final ms = await app.library.listenedMs(_songs.map((s) => s.id).toSet());
    if (mounted) setState(() => _listenedMs = ms);
  }

  Future<void> _loadInfo() async {
    if (widget.name.isEmpty) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final i = await YtMusic.artist(widget.name, knownTitles: _songs.map((s) => s.title));
      if (!mounted) return;
      _show(i);
      if (i != null && i.partial) {
        setState(() => _loadingMore = true);
        final full = await YtMusic.artistFull(i);
        if (mounted) _show(full);
      }
    } catch (e) {
      debugPrint('artist profile failed: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = _loadingMore = false);
    }
  }

  void _show(ArtistInfo? i) => setState(() {
    _info = i;
    _loading = false;
    _missing = [
      for (final t in i?.songs ?? const <OnlineTrack>[])
        if (ownedId(t) == null) t,
    ];
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final songs = _songs;
        final info = _info;
        final tab = _tab;
        final header = _header(context, songs, tab);
        if (tab == _Tab.mine) {
          return TrackList(
            songs: songs,
            header: header,
            emptyBuilder: (_) => const EmptyState(
              icon: Icons.library_music_outlined,
              title: 'У бібліотеці ще немає треків',
              text: 'Відкрийте «Не скачані» й завантажте одним дотиком.',
            ),
          );
        }
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: header),
            if (info == null)
              SliverToBoxAdapter(child: _placeholder(context))
            else
              ...switch (tab) {
                _Tab.missing => _online(context, _missing),
                _Tab.all => _online(context, info.songs),
                _Tab.albums => _albums(context, info),
                _ => [_related(context, info)],
              },
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        );
      },
    );
  }

  Widget _placeholder(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: _loading
        ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
        : EmptyState(
            icon: _failed ? Icons.cloud_off_rounded : Icons.person_search_rounded,
            title: _failed ? 'Немає з\'єднання' : 'Профіль не знайдено',
            text: _failed
                ? 'Не вдалося завантажити дані з YouTube Music.'
                : 'На YouTube Music немає виконавця з такою назвою.',
            action: _failed
                ? PillButton(label: 'Спробувати ще', icon: Icons.refresh_rounded, onTap: _loadInfo)
                : null,
          ),
  );

  Widget _header(BuildContext context, List<Song> songs, _Tab tab) {
    final c = context.c;
    final info = _info;
    final name = widget.name.isEmpty ? 'Невідомий виконавець' : widget.name;
    final compact = isCompact(context);
    final plays = songs.fold<int>(0, (a, s) => a + s.playCount);
    final localAlbums = {
      for (final s in songs)
        if (s.album.isNotEmpty) Album.albumKey(s.album, albumArtistOf(s)),
    };
    final photo = info?.photo;
    final cover = songs.isEmpty ? null : Artist(widget.name, songs).coverFile;
    final size = compact ? 160.0 : 180.0;
    final fallback = Cover(cover, size: size, radius: size / 2, seed: widget.name);
    final hasInfo = info != null || _loading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HeroHeader(
          kind: 'Виконавець',
          title: name,
          onTitleTap: songs.isEmpty || widget.name.isEmpty
              ? null
              : () => renameArtistDialog(context, widget.name),
          meta: [
            if (songs.isNotEmpty) tracksCount(songs.length),
            if (localAlbums.isNotEmpty) '${localAlbums.length} альб.',
            if (plays > 0) 'прослухано $plays×',
            if (_listenedMs >= 60000) formatLongDuration(Duration(milliseconds: _listenedMs)),
            if (info?.listeners.isNotEmpty ?? false) info!.listeners,
          ].join(' · '),
          cover: photo == null
              ? fallback
              : ClipOval(
                  child: Image.network(
                    photo,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    cacheHeight: 540,
                    frameBuilder: (_, child, frame, sync) => frame == null && !sync ? fallback : child,
                    errorBuilder: (_, _, _) => fallback,
                  ),
                ),
          actions: PlayButtons(
            ids: songs.map((s) => s.id).toList(),
            extra: [
              if (songs.isNotEmpty && widget.name.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconBtn(
                  Icons.edit_outlined,
                  tooltip: 'Перейменувати виконавця',
                  onTap: () => renameArtistDialog(context, widget.name),
                ),
              ],
            ],
          ),
        ),
        if (info != null && info.description.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 16),
            child: GestureDetector(
              onTap: () => setState(() => _bioOpen = !_bioOpen),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    info.description,
                    maxLines: _bioOpen ? null : 3,
                    overflow: _bioOpen ? null : TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, height: 1.5, color: c.text2),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _bioOpen ? 'Згорнути' : 'Читати далі',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.accent),
                  ),
                ],
              ),
            ),
          ),
        if (widget.name.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 12),
            child: Row(
              children: [
                for (final (t, label, show) in [
                  (_Tab.mine, 'Мої треки · ${songs.length}', true),
                  (
                    _Tab.missing,
                    info == null
                        ? 'Не скачані'
                        : 'Не скачані · ${_missing.where((t) => ownedId(t) == null).length}',
                    true,
                  ),
                  (_Tab.all, info == null ? 'Усі треки' : 'Усі треки · ${info.songs.length}', hasInfo),
                  (_Tab.albums, 'Альбоми й сингли', hasInfo),
                  (_Tab.related, 'Схожі', hasInfo),
                ])
                  if (show)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoicePill(
                        label: label,
                        active: t == tab,
                        onTap: () => setState(() => _tab = t),
                      ),
                    ),
              ],
            ),
          ),
      ],
    );
  }

  /// Треки з інтернету за популярністю; ті, що вже є, грають, решта — завантажується.
  List<Widget> _online(BuildContext context, List<OnlineTrack> tracks) => [
    SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ListenableBuilder(
            listenable: Listenable.merge([app.downloader, app.library]),
            builder: (context, _) {
              final missing = tracks.where((t) => !isOwned(t)).toList();
              return PillButton(
                label: missing.isEmpty ? 'Усе вже завантажено' : 'Завантажити всі (${missing.length})',
                icon: missing.isEmpty ? Icons.check_rounded : Icons.download_rounded,
                onTap: missing.isEmpty ? null : () => _downloadAll(context, missing),
              );
            },
          ),
        ),
      ),
    ),
    SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
      sliver: SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (_, i) =>
            OnlineTrackRow(key: ValueKey(tracks[i].url), track: tracks[i], artistLink: false),
      ),
    ),
    if (_loadingMore)
      const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        ),
      ),
  ];

  Future<void> _downloadAll(BuildContext context, List<OnlineTrack> tracks) async {
    // Випадковий дотик не має запускати сотню завантажень.
    if (tracks.length > 20) {
      final ok = await confirm(
        context,
        title: 'Завантажити ${tracksCount(tracks.length)}?',
        text: 'Вони качатимуться по черзі у фоні. Скасувати можна на сторінці «Завантаження».',
        action: 'Завантажити',
        danger: false,
      );
      if (!ok) return;
    }
    app.downloader.addTracks(tracks);
  }

  List<Widget> _albums(BuildContext context, ArtistInfo info) {
    final own = app.library.albums
        .where((a) => splitArtists(a.artist).any((n) => n.toLowerCase() == widget.name.toLowerCase()))
        .toList();
    return [
      if (own.isNotEmpty) ...[
        SliverToBoxAdapter(child: _title(context, 'У бібліотеці')),
        _grid(context, own.length, (i, size) {
          final a = own[i];
          return CoverCard(
            size: size,
            coverFile: a.coverFile,
            seed: a.name,
            title: a.name,
            subtitle: [if (a.year != null) '${a.year}', tracksCount(a.songs.length)].join(' · '),
            onTap: () => app.nav.go(AlbumRoute(a.key)),
            onPlay: () => app.player.playSongs(a.songs.map((s) => s.id).toList(), shuffled: false),
          );
        }),
      ],
      SliverToBoxAdapter(child: _title(context, 'Дискографія')),
      _grid(context, info.albums.length, (i, size) {
        final a = info.albums[i];
        return CoverCard(
          size: size,
          coverFile: null,
          imageUrl: a.thumb,
          seed: a.title,
          title: a.title,
          subtitle: a.subtitle,
          onTap: () => _showRelease(context, a),
        );
      }),
    ];
  }

  /// Реліз відкривається списком: можна взяти його цілком або окремі пісні.
  Future<void> _showRelease(BuildContext context, ArtistCard a) async {
    final view = _ReleaseView(card: a, onDownload: () => _downloadAlbum(context, a));
    if (isCompact(context)) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: context.c.surface,
        builder: (ctx) => SizedBox(height: MediaQuery.sizeOf(ctx).height * 0.85, child: view),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: ctx.c.surface,
          child: SizedBox(width: 560, height: MediaQuery.sizeOf(ctx).height * 0.75, child: view),
        ),
      );
    }
  }

  Future<void> _downloadAlbum(BuildContext context, ArtistCard a) async {
    toast(context, 'Додаю «${a.title}» у завантаження…');
    await app.downloader.addUrl('https://music.youtube.com/playlist?list=${a.id}', wholePlaylist: true);
    final error = app.downloader.analyzeError;
    if (error != null && context.mounted) toast(context, error);
  }

  Widget _related(BuildContext context, ArtistInfo info) => _grid(context, info.related.length, (i, size) {
    final a = info.related[i];
    return CoverCard(
      size: size,
      round: true,
      coverFile: app.library.findArtist(a.title)?.coverFile,
      imageUrl: a.thumb,
      seed: a.title,
      title: a.title,
      subtitle: a.subtitle,
      onTap: () => app.nav.go(ArtistRoute(a.title)),
    );
  });

  Widget _title(BuildContext context, String t) => Padding(
    padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 8),
    child: Text(
      t,
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.c.text),
    ),
  );

  Widget _grid(BuildContext context, int count, Widget Function(int i, double size) card) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
    sliver: SliverGrid.builder(
      itemCount: count,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        mainAxisExtent: 250,
      ),
      itemBuilder: (_, i) => LayoutBuilder(builder: (_, cons) => card(i, cons.maxWidth - 16)),
    ),
  );
}

/// Треки альбому чи синглу з YouTube Music.
class _ReleaseView extends StatefulWidget {
  const _ReleaseView({required this.card, required this.onDownload});
  final ArtistCard card;
  final VoidCallback onDownload;

  @override
  State<_ReleaseView> createState() => _ReleaseViewState();
}

class _ReleaseViewState extends State<_ReleaseView> {
  late Future<List<OnlineTrack>> _tracks = YtMusic.playlistTracks(widget.card.id);

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.card.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
                      ),
                      const SizedBox(height: 2),
                      Text(widget.card.subtitle, style: TextStyle(fontSize: 13, color: c.text2)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                PillButton(
                  label: 'Увесь реліз',
                  icon: Icons.download_rounded,
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onDownload();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder(
              future: _tracks,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                }
                final tracks = snap.data ?? const <OnlineTrack>[];
                if (tracks.isEmpty) {
                  return EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Не вдалося завантажити список',
                    action: PillButton(
                      label: 'Спробувати ще',
                      icon: Icons.refresh_rounded,
                      onTap: () => setState(() {
                        _tracks = YtMusic.playlistTracks(widget.card.id);
                      }),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: tracks.length,
                  itemBuilder: (_, i) => OnlineTrackRow(track: tracks[i], artistLink: false),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
