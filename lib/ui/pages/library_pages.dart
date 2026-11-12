import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/track_list.dart';
import 'online_search.dart';

Widget _importEmpty(BuildContext context, VoidCallback onImport) => EmptyState(
  icon: Icons.library_music_outlined,
  title: 'Бібліотека порожня',
  text: 'Перетягніть файли або папки у вікно,\nабо натисніть кнопку нижче. MP3, WAV, FLAC, OGG, M4A…',
  action: PillButton(label: 'Додати музику', icon: Icons.add_rounded, primary: true, onTap: onImport),
);

/// Кнопки «Грати» / «Перемішати» для заголовків.
class PlayButtons extends StatelessWidget {
  const PlayButtons({super.key, required this.ids, this.extra = const []});
  final List<int> ids;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PillButton(
          label: 'Грати',
          icon: Icons.play_arrow_rounded,
          primary: true,
          onTap: ids.isEmpty ? null : () => app.player.playSongs(ids, shuffled: false),
        ),
        const SizedBox(width: 8),
        PillButton(
          label: 'Перемішати',
          icon: Icons.shuffle_rounded,
          onTap: ids.isEmpty ? null : () => app.player.playSongs(ids, shuffled: true),
        ),
        ...extra,
      ],
    );
  }
}

// ---------------- Треки / Улюблені ----------------

class TracksPage extends StatelessWidget {
  const TracksPage({super.key, required this.onImport, this.likedOnly = false});
  final VoidCallback onImport;
  final bool likedOnly;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final songs = likedOnly ? app.library.songs.where((s) => s.liked).toList() : app.library.songs;
        final total = songs.fold<int>(0, (a, s) => a + s.durationMs);
        return TrackList(
          songs: songs,
          header: PageTitle(
            likedOnly ? 'Улюблені' : 'Треки',
            subtitle: songs.isEmpty
                ? null
                : '${tracksCount(songs.length)} · ${formatLongDuration(Duration(milliseconds: total))}',
            trailing: PlayButtons(ids: songs.map((s) => s.id).toList()),
          ),
          emptyBuilder: (context) => likedOnly
              ? const EmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: 'Тут поки порожньо',
                  text: 'Натисніть ♥ біля треку, щоб додати його в улюблені.',
                )
              : _importEmpty(context, onImport),
        );
      },
    );
  }
}

// ---------------- Головна ----------------

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onImport});
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final lib = app.library;
        if (lib.songs.isEmpty) return _importEmpty(context, onImport);
        final recent = lib.songs.take(20).toList();
        final played = lib.songs.where((s) => s.lastPlayedAt != null).toList()
          ..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
        final top = lib.songs.where((s) => s.playCount > 0).toList()
          ..sort((a, b) => b.playCount.compareTo(a.playCount));
        final hour = DateTime.now().hour;
        final greet = hour < 6
            ? 'Доброї ночі'
            : hour < 12
            ? 'Доброго ранку'
            : hour < 18
            ? 'Доброго дня'
            : 'Доброго вечора';
        return ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            PageTitle(
              greet,
              subtitle: '${tracksCount(lib.songs.length)} у бібліотеці',
              trailing: PlayButtons(ids: lib.songs.map((s) => s.id).toList()),
            ),
            _Shelf(title: 'Нещодавно додані', songs: recent),
            if (played.isNotEmpty) _Shelf(title: 'Нещодавно слухали', songs: played.take(20).toList()),
            if (top.isNotEmpty) _Shelf(title: 'Найчастіше', songs: top.take(20).toList()),
            if (lib.albums.isNotEmpty) _AlbumShelf(albums: lib.albums.take(20).toList()),
          ],
        );
      },
    );
  }
}

class _Shelf extends StatelessWidget {
  const _Shelf({required this.title, required this.songs});
  final String title;
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 16, hpad(context), 12),
          child: Text(
            title,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
          ),
        ),
        SizedBox(
          height: 240,
          child: ListView.separated(
            padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
            scrollDirection: Axis.horizontal,
            itemCount: songs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 4),
            itemBuilder: (context, i) {
              final s = songs[i];
              return CoverCard(
                coverFile: s.coverFile,
                seed: s.album.isEmpty ? s.id : s.album,
                title: s.title,
                subtitle: displayArtist(s),
                onTap: () => app.player.playSongs(songs.map((x) => x.id).toList(), start: i),
                onPlay: () => app.player.playSongs(songs.map((x) => x.id).toList(), start: i),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AlbumShelf extends StatelessWidget {
  const _AlbumShelf({required this.albums});
  final List<Album> albums;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 16, hpad(context), 12),
          child: Text(
            'Альбоми',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
          ),
        ),
        SizedBox(
          height: 240,
          child: ListView.separated(
            padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
            scrollDirection: Axis.horizontal,
            itemCount: albums.length,
            separatorBuilder: (_, _) => const SizedBox(width: 4),
            itemBuilder: (context, i) {
              final a = albums[i];
              return CoverCard(
                coverFile: a.coverFile,
                seed: a.name,
                title: a.name,
                subtitle: a.artist.isEmpty ? 'Різні виконавці' : a.artist,
                onTap: () => app.nav.go(AlbumRoute(a.key)),
                onPlay: () => app.player.playSongs(a.songs.map((s) => s.id).toList(), shuffled: false),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Картка з обкладинкою, назвою та кнопкою «грати» при наведенні.
class CoverCard extends StatelessWidget {
  const CoverCard({
    super.key,
    required this.coverFile,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onPlay,
    this.seed,
    this.size = 160,
    this.round = false,
    this.onSecondaryTapDown,
  });
  final String? coverFile;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final Object? seed;
  final double size;
  final bool round;
  final void Function(TapDownDetails)? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return HoverBox(
      onTap: onTap,
      onSecondaryTapDown: onSecondaryTapDown,
      radius: 12,
      builder: (context, hover) => Padding(
        padding: const EdgeInsets.all(8),
        child: SizedBox(
          width: size,
          child: Column(
            crossAxisAlignment: round ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(round ? size : 8),
                      boxShadow: const [
                        BoxShadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 6)),
                      ],
                    ),
                    child: Cover(coverFile, size: size, radius: round ? size / 2 : 8, seed: seed),
                  ),
                  if (onPlay != null)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: AnimatedOpacity(
                        opacity: hover ? 1 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: AnimatedSlide(
                          offset: hover ? Offset.zero : const Offset(0, 0.3),
                          duration: const Duration(milliseconds: 150),
                          child: GestureDetector(
                            onTap: onPlay,
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: c.accent,
                                shape: BoxShape.circle,
                                boxShadow: const [BoxShadow(color: Color(0x60000000), blurRadius: 10)],
                              ),
                              child: Icon(Icons.play_arrow_rounded, color: c.onAccent, size: 26),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: round ? TextAlign.center : TextAlign.start,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: round ? TextAlign.center : TextAlign.start,
                style: TextStyle(fontSize: 12, color: c.text2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- Альбоми ----------------

class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final albums = app.library.albums;
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageTitle('Альбоми', subtitle: albums.isEmpty ? null : '${albums.length}'),
            ),
            if (albums.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.album_outlined,
                  title: 'Альбомів поки немає',
                  text: 'Альбоми з\'являться, коли у треків буде заповнене поле «Альбом».',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hpad(context) - 8, 0, hpad(context) - 8, 32),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: 264,
                  ),
                  delegate: SliverChildBuilderDelegate((context, i) {
                    final a = albums[i];
                    return LayoutBuilder(
                      builder: (context, cons) => CoverCard(
                        size: cons.maxWidth - 16,
                        coverFile: a.coverFile,
                        seed: a.name,
                        title: a.name,
                        subtitle: [
                          if (a.artist.isNotEmpty) a.artist,
                          if (a.year != null) '${a.year}',
                        ].join(' · '),
                        onTap: () => app.nav.go(AlbumRoute(a.key)),
                        onPlay: () =>
                            app.player.playSongs(a.songs.map((s) => s.id).toList(), shuffled: false),
                        onSecondaryTapDown: (d) => _albumMenu(context, d.globalPosition, a),
                      ),
                    );
                  }, childCount: albums.length),
                ),
              ),
          ],
        );
      },
    );
  }
}

Future<void> _albumMenu(BuildContext context, Offset pos, Album a) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final v = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
    items: const [
      PopupMenuItem(value: 'play', height: 36, child: Text('Відтворити')),
      PopupMenuItem(value: 'next', height: 36, child: Text('Грати наступним')),
      PopupMenuItem(value: 'queue', height: 36, child: Text('Додати в чергу')),
      PopupMenuItem(value: 'playlist', height: 36, child: Text('Додати в плейлист…')),
      PopupMenuItem(value: 'rename', height: 36, child: Text('Перейменувати альбом…')),
    ],
  );
  if (!context.mounted) return;
  final ids = a.songs.map((s) => s.id).toList();
  switch (v) {
    case 'play':
      app.player.playSongs(ids, shuffled: false);
    case 'next':
      app.player.playNext(ids);
    case 'queue':
      app.player.addToQueue(ids);
    case 'playlist':
      addToPlaylistDialog(context, ids);
    case 'rename':
      renameAlbumDialog(context, a);
  }
}

/// Великий заголовок для альбому / плейлиста / виконавця.
class HeroHeader extends StatelessWidget {
  const HeroHeader({
    super.key,
    required this.kind,
    required this.title,
    required this.meta,
    required this.cover,
    required this.actions,
    this.onTitleTap,
  });
  final String kind;
  final String title;
  final String meta;
  final Widget cover;
  final Widget actions;
  final VoidCallback? onTitleTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final compact = isCompact(context);
    final shadowed = Container(
      decoration: const BoxDecoration(
        boxShadow: [BoxShadow(color: Color(0x60000000), blurRadius: 30, offset: Offset(0, 10))],
      ),
      child: cover,
    );
    final texts = <Widget>[
      Text(
        kind.toUpperCase(),
        style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: c.text2),
      ),
      const SizedBox(height: 8),
      GestureDetector(
        onTap: onTitleTap,
        child: MouseRegion(
          cursor: onTitleTap != null ? SystemMouseCursors.text : MouseCursor.defer,
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: compact ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              fontSize: compact ? 26 : 40,
              fontWeight: FontWeight.w800,
              letterSpacing: compact ? -0.6 : -1.2,
              height: 1.1,
              color: c.text,
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Text(
        meta,
        textAlign: compact ? TextAlign.center : TextAlign.start,
        style: TextStyle(fontSize: 13, color: c.text2),
      ),
      const SizedBox(height: 18),
      // На вузькому екрані кнопки можуть не вміститися — даємо їм прокручуватися.
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: actions),
    ];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [c.accent.withValues(alpha: 0.18), c.bg.withValues(alpha: 0)],
        ),
      ),
      padding: EdgeInsets.fromLTRB(hpad(context), compact ? 16 : 28, hpad(context), 24),
      child: compact
          // Телефон: обкладинка зверху по центру, текст під нею.
          ? Column(children: [shadowed, const SizedBox(height: 20), ...texts])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                shadowed,
                const SizedBox(width: 28),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: texts),
                ),
              ],
            ),
    );
  }
}

class AlbumPage extends StatelessWidget {
  const AlbumPage({super.key, required this.albumKey});
  final String albumKey;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final a = app.library.findAlbum(albumKey);
        if (a == null) {
          return const EmptyState(icon: Icons.album_outlined, title: 'Альбом не знайдено');
        }
        final total = a.songs.fold<int>(0, (x, s) => x + s.durationMs);
        return TrackList(
          songs: a.songs,
          sortable: false,
          showAlbum: false,
          useTrackNumbers: true,
          header: HeroHeader(
            kind: 'Альбом',
            title: a.name,
            onTitleTap: () => renameAlbumDialog(context, a),
            meta: [
              if (a.artist.isNotEmpty) a.artist,
              if (a.year != null) '${a.year}',
              tracksCount(a.songs.length),
              formatLongDuration(Duration(milliseconds: total)),
            ].join(' · '),
            cover: Cover(a.coverFile, size: 200, radius: 10, seed: a.name),
            actions: PlayButtons(
              ids: a.songs.map((s) => s.id).toList(),
              extra: [
                const SizedBox(width: 8),
                IconBtn(
                  Icons.edit_outlined,
                  tooltip: 'Перейменувати альбом',
                  onTap: () => renameAlbumDialog(context, a),
                ),
                if (a.artist.isNotEmpty)
                  IconBtn(
                    Icons.person_outline_rounded,
                    tooltip: 'До виконавця',
                    onTap: () => app.nav.go(ArtistRoute(a.artist)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------- Виконавці ----------------

class ArtistsPage extends StatelessWidget {
  const ArtistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final artists = app.library.artists;
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageTitle('Виконавці', subtitle: artists.isEmpty ? null : '${artists.length}'),
            ),
            if (artists.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.person_outline_rounded, title: 'Виконавців поки немає'),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hpad(context) - 8, 0, hpad(context) - 8, 32),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    mainAxisExtent: 256,
                  ),
                  delegate: SliverChildBuilderDelegate((context, i) {
                    final a = artists[i];
                    final name = a.name.isEmpty ? 'Невідомий виконавець' : a.name;
                    return LayoutBuilder(
                      builder: (context, cons) => CoverCard(
                        size: cons.maxWidth - 16,
                        round: true,
                        coverFile: a.coverFile,
                        seed: a.name,
                        title: name,
                        subtitle: tracksCount(a.songs.length),
                        onTap: () => app.nav.go(ArtistRoute(a.name)),
                        onPlay: () =>
                            app.player.playSongs(a.songs.map((s) => s.id).toList(), shuffled: false),
                        onSecondaryTapDown: a.name.isEmpty
                            ? null
                            : (d) => _artistMenu(context, d.globalPosition, a),
                      ),
                    );
                  }, childCount: artists.length),
                ),
              ),
          ],
        );
      },
    );
  }
}

Future<void> _artistMenu(BuildContext context, Offset pos, Artist a) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final v = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
    items: const [
      PopupMenuItem(value: 'play', height: 36, child: Text('Відтворити')),
      PopupMenuItem(value: 'shuffle', height: 36, child: Text('Перемішати')),
      PopupMenuItem(value: 'rename', height: 36, child: Text('Перейменувати виконавця…')),
    ],
  );
  if (!context.mounted) return;
  final ids = a.songs.map((s) => s.id).toList();
  switch (v) {
    case 'play':
      app.player.playSongs(ids, shuffled: false);
    case 'shuffle':
      app.player.playSongs(ids, shuffled: true);
    case 'rename':
      renameArtistDialog(context, a.name);
  }
}

class ArtistPage extends StatelessWidget {
  const ArtistPage({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final a = app.library.findArtist(name);
        if (a == null) {
          return const EmptyState(icon: Icons.person_outline_rounded, title: 'Виконавця не знайдено');
        }
        final albums = app.library.albums
            .where((al) => al.songs.any((s) => s.artist.toLowerCase() == a.name.toLowerCase()))
            .toList();
        final display = a.name.isEmpty ? 'Невідомий виконавець' : a.name;
        return TrackList(
          songs: a.songs,
          showAlbum: true,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HeroHeader(
                kind: 'Виконавець',
                title: display,
                onTitleTap: a.name.isEmpty ? null : () => renameArtistDialog(context, a.name),
                meta: [
                  tracksCount(a.songs.length),
                  if (albums.isNotEmpty) '${albums.length} альб.',
                ].join(' · '),
                cover: Cover(a.coverFile, size: 180, radius: 90, seed: a.name),
                actions: PlayButtons(
                  ids: a.songs.map((s) => s.id).toList(),
                  extra: [
                    const SizedBox(width: 8),
                    if (a.name.isNotEmpty)
                      IconBtn(
                        Icons.edit_outlined,
                        tooltip: 'Перейменувати виконавця',
                        onTap: () => renameArtistDialog(context, a.name),
                      ),
                  ],
                ),
              ),
              if (albums.isNotEmpty)
                SizedBox(
                  height: 240,
                  child: ListView(
                    padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final al in albums)
                        CoverCard(
                          coverFile: al.coverFile,
                          seed: al.name,
                          title: al.name,
                          subtitle: al.year?.toString() ?? tracksCount(al.songs.length),
                          onTap: () => app.nav.go(AlbumRoute(al.key)),
                          onPlay: () =>
                              app.player.playSongs(al.songs.map((s) => s.id).toList(), shuffled: false),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------- Плейлист ----------------

class PlaylistPage extends StatelessWidget {
  const PlaylistPage({super.key, required this.id});
  final int id;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final lib = app.library;
        final pl = lib.playlists.where((p) => p.id == id).firstOrNull;
        if (pl == null) {
          return const EmptyState(icon: Icons.queue_music_rounded, title: 'Плейлист не знайдено');
        }
        final entries = (lib.entries[id] ?? const <PlaylistEntry>[])
            .where((e) => lib.byId.containsKey(e.trackId))
            .toList();
        final songs = [for (final e in entries) lib.byId[e.trackId]!];
        final total = songs.fold<int>(0, (x, s) => x + s.durationMs);
        return TrackList(
          key: ValueKey('pl$id'),
          songs: songs,
          playlistId: id,
          entryIds: entries.map((e) => e.id).toList(),
          header: HeroHeader(
            kind: 'Плейлист',
            title: pl.name,
            onTitleTap: () async {
              final n = await promptText(context, title: 'Перейменувати плейлист', initial: pl.name);
              if (n != null) await lib.renamePlaylist(id, n);
            },
            meta: songs.isEmpty
                ? 'Порожній'
                : '${tracksCount(songs.length)} · ${formatLongDuration(Duration(milliseconds: total))}',
            cover: PlaylistMosaic(songs: songs, size: 200),
            actions: PlayButtons(
              ids: songs.map((s) => s.id).toList(),
              extra: [
                const SizedBox(width: 8),
                IconBtn(
                  Icons.edit_outlined,
                  tooltip: 'Перейменувати',
                  onTap: () async {
                    final n = await promptText(context, title: 'Перейменувати плейлист', initial: pl.name);
                    if (n != null) await lib.renamePlaylist(id, n);
                  },
                ),
                IconBtn(
                  Icons.ios_share_rounded,
                  tooltip: 'Експорт у M3U',
                  onTap: songs.isEmpty ? null : () => exportM3uDialog(context, pl.name, songs),
                ),
                IconBtn(
                  Icons.delete_outline_rounded,
                  tooltip: 'Видалити плейлист',
                  onTap: () async {
                    if (await confirm(
                      context,
                      title: 'Видалити плейлист?',
                      text: '«${pl.name}» буде видалено. Самі треки залишаться в бібліотеці.',
                    )) {
                      app.nav.go(const HomeRoute());
                      await lib.deletePlaylist(id);
                    }
                  },
                ),
              ],
            ),
          ),
          emptyBuilder: (context) => const EmptyState(
            icon: Icons.playlist_add_rounded,
            title: 'Плейлист порожній',
            text: 'Перетягніть сюди треки з бібліотеки на назву плейлиста зліва\nабо скористайтеся меню «Додати в плейлист».',
          ),
        );
      },
    );
  }
}

/// Обкладинка плейлиста з 4 перших різних обкладинок.
class PlaylistMosaic extends StatelessWidget {
  const PlaylistMosaic({super.key, required this.songs, required this.size});
  final List<Song> songs;
  final double size;

  @override
  Widget build(BuildContext context) {
    final covers = <String>[];
    for (final s in songs) {
      if (s.coverFile != null && !covers.contains(s.coverFile)) covers.add(s.coverFile!);
      if (covers.length == 4) break;
    }
    if (covers.length < 4) {
      return Cover(covers.firstOrNull, size: size, radius: 10, seed: songs.length);
    }
    final h = size / 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: Wrap(children: [for (final c in covers) Cover(c, size: h, radius: 0)]),
      ),
    );
  }
}

// ---------------- Пошук ----------------

class SearchPage extends StatelessWidget {
  const SearchPage({super.key});

  static bool _match(String hay, List<String> words) {
    final h = hay.toLowerCase();
    return words.every(h.contains);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.nav]),
      builder: (context, _) {
        final c = context.c;
        final words = app.nav.query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
        if (words.isEmpty) return const SizedBox();
        final lib = app.library;
        final songs = lib.songs
            .where((s) => _match('${s.title} ${s.artist} ${s.album} ${s.genre}', words))
            .toList();
        final albums = lib.albums.where((a) => _match('${a.name} ${a.artist}', words)).take(12).toList();
        final artists = lib.artists
            .where((a) => a.name.isNotEmpty && _match(a.name, words))
            .take(12)
            .toList();
        final nothingLocal = songs.isEmpty && albums.isEmpty && artists.isEmpty;
        // Якщо в бібліотеці нічого — одразу показуємо інтернет.
        final online = app.nav.searchOnline || nothingLocal;
        final tabs = _SearchTabs(online: online, localCount: songs.length);
        if (online) {
          return ListView(
            children: [
              PageTitle('Пошук', subtitle: '«${app.nav.query.trim()}»'),
              tabs,
              OnlineSearchView(query: app.nav.query),
            ],
          );
        }
        return TrackList(
          songs: songs,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageTitle('Пошук', subtitle: '«${app.nav.query.trim()}» · ${tracksCount(songs.length)}'),
              tabs,
              if (artists.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 4),
                  child: Text(
                    'Виконавці',
                    style: TextStyle(fontWeight: FontWeight.w700, color: c.text),
                  ),
                ),
                SizedBox(
                  height: 190,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
                    children: [
                      for (final a in artists)
                        CoverCard(
                          size: 120,
                          round: true,
                          coverFile: a.coverFile,
                          seed: a.name,
                          title: a.name,
                          subtitle: tracksCount(a.songs.length),
                          onTap: () => app.nav.go(ArtistRoute(a.name)),
                        ),
                    ],
                  ),
                ),
              ],
              if (albums.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 4),
                  child: Text(
                    'Альбоми',
                    style: TextStyle(fontWeight: FontWeight.w700, color: c.text),
                  ),
                ),
                SizedBox(
                  height: 190,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
                    children: [
                      for (final a in albums)
                        CoverCard(
                          size: 120,
                          coverFile: a.coverFile,
                          seed: a.name,
                          title: a.name,
                          subtitle: a.artist,
                          onTap: () => app.nav.go(AlbumRoute(a.key)),
                          onPlay: () =>
                              app.player.playSongs(a.songs.map((s) => s.id).toList(), shuffled: false),
                        ),
                    ],
                  ),
                ),
              ],
              if (songs.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(hpad(context), 12, hpad(context), 4),
                  child: Text(
                    'Треки',
                    style: TextStyle(fontWeight: FontWeight.w700, color: c.text),
                  ),
                ),
            ],
          ),
          emptyBuilder: (context) => albums.isEmpty && artists.isEmpty
              ? const EmptyState(icon: Icons.search_off_rounded, title: 'Нічого не знайдено')
              : const SizedBox(),
        );
      },
    );
  }
}

class _SearchTabs extends StatelessWidget {
  const _SearchTabs({required this.online, required this.localCount});
  final bool online;
  final int localCount;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget tab(String label, bool active, VoidCallback onTap) => MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: active ? c.accent : Colors.transparent, width: 2)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? c.text : c.text2,
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 32, 12),
      child: Row(
        children: [
          tab('У бібліотеці · $localCount', !online, () => app.nav.setSearchOnline(false)),
          tab('В інтернеті', online, () => app.nav.setSearchOnline(true)),
        ],
      ),
    );
  }
}
