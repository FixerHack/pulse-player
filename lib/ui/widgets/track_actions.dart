import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/paths.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../pages/artist_page.dart';
import 'common.dart';

/// Пункт меню: на комп'ютері — випадне меню, на телефоні — нижня шторка.
class MenuAction {
  const MenuAction(this.icon, this.label, this.run, {this.danger = false}) : divider = false;
  const MenuAction.divider() : icon = Icons.remove, label = '', run = _noop, danger = false, divider = true;

  final IconData icon;
  final String label;
  final VoidCallback run;
  final bool danger;
  final bool divider;

  static void _noop() {}
}

/// Показує дії як випадне меню біля курсора або як нижню шторку (на телефоні).
Future<void> showActions(
  BuildContext context,
  Offset position,
  List<MenuAction> actions, {
  Widget? header,
}) async {
  final c = context.c;
  if (isCompact(context)) {
    final fn = await showModalBottomSheet<VoidCallback>(
      context: context,
      backgroundColor: c.surface,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(
            shrinkWrap: true,
            children: [
              if (header != null) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: header),
              for (final a in actions)
                if (a.divider)
                  Divider(height: 12, color: c.border)
                else
                  ListTile(
                    leading: Icon(a.icon, color: a.danger ? c.danger : c.text2),
                    title: Text(a.label, style: TextStyle(fontSize: 15, color: a.danger ? c.danger : c.text)),
                    onTap: () => Navigator.pop(ctx, a.run),
                  ),
            ],
          ),
        ),
      ),
    );
    fn?.call();
    return;
  }
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final fn = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      for (final a in actions)
        if (a.divider)
          const PopupMenuDivider(height: 8)
        else
          PopupMenuItem<VoidCallback>(
            value: a.run,
            height: 36,
            child: Row(
              children: [
                Icon(a.icon, size: 18, color: a.danger ? c.danger : c.text2),
                const SizedBox(width: 12),
                Text(a.label, style: TextStyle(fontSize: 13, color: a.danger ? c.danger : c.text)),
              ],
            ),
          ),
    ],
  );
  fn?.call();
}

/// Контекстне меню для одного або кількох треків.
Future<void> showTrackMenu(
  BuildContext context,
  Offset position,
  List<Song> songs, {
  int? playlistId,
  List<int>? playlistEntryIds,
  int? queueIndex,
}) async {
  if (songs.isEmpty) return;
  final ids = songs.map((s) => s.id).toList();
  final single = songs.length == 1 ? songs.first : null;
  final p = app.player;
  final lib = app.library;
  final c = context.c;

  final actions = <MenuAction>[
    MenuAction(Icons.play_arrow_rounded, 'Відтворити', () => p.playSongs(ids)),
    MenuAction(Icons.playlist_play_rounded, 'Грати наступним', () {
      p.playNext(ids);
      toast(context, songs.length == 1 ? 'Буде наступним' : '${songs.length} треків — наступні');
    }),
    MenuAction(Icons.queue_music_rounded, 'Додати в чергу', () {
      p.addToQueue(ids);
      toast(context, 'Додано в чергу');
    }),
    MenuAction(Icons.playlist_add_rounded, 'Додати в плейлист…', () => addToPlaylistDialog(context, ids)),
    if (queueIndex != null)
      MenuAction(
        Icons.remove_circle_outline_rounded,
        'Прибрати з черги',
        () => p.removeFromQueue(queueIndex),
      ),
    if (playlistId != null && playlistEntryIds != null)
      MenuAction(
        Icons.remove_circle_outline_rounded,
        'Прибрати з плейлиста',
        () => lib.removeFromPlaylist(playlistId, playlistEntryIds),
      ),
    const MenuAction.divider(),
    if (single != null && single.album.isNotEmpty)
      MenuAction(
        Icons.album_outlined,
        'Перейти до альбому',
        () => app.nav.go(AlbumRoute(Album.albumKey(single.album, albumArtistOf(single)))),
      ),
    if (single != null && single.artist.isNotEmpty)
      MenuAction(
        Icons.person_outline_rounded,
        'Перейти до виконавця',
        () => openArtist(context, single.artist, position),
      ),
    if (single != null)
      MenuAction(Icons.edit_outlined, 'Редагувати…', () => editSongDialog(context, single))
    else
      MenuAction(
        Icons.edit_outlined,
        'Редагувати ${songs.length} треків…',
        () => bulkEditDialog(context, ids),
      ),
    if (single != null)
      MenuAction(Icons.image_search_rounded, 'Знайти обкладинку онлайн', () async {
        toast(context, 'Шукаю обкладинку…');
        final ok = await app.online.findCover(single);
        if (context.mounted) toast(context, ok ? 'Обкладинку знайдено' : 'Обкладинку не знайдено');
      }),
    if (single != null)
      MenuAction(
        single.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        single.liked ? 'Прибрати з улюблених' : 'Додати в улюблені',
        () => lib.setLiked(single.id, !single.liked),
      )
    else
      MenuAction(Icons.favorite_border_rounded, 'Додати в улюблені', () {
        for (final id in ids) {
          lib.setLiked(id, true);
        }
      }),
    if (single != null && Platform.isWindows)
      MenuAction(Icons.folder_open_outlined, 'Показати у провіднику', () {
        Process.run('explorer.exe', ['/select,', AppPaths.song(single.fileName)]);
      }),
    const MenuAction.divider(),
    MenuAction(
      Icons.delete_outline_rounded,
      songs.length == 1 ? 'Видалити з бібліотеки…' : 'Видалити ${songs.length} треків…',
      () async {
        final ok = await confirm(
          context,
          title: 'Видалити з бібліотеки?',
          text: songs.length == 1
              ? '«${single!.title}» буде видалено з плеєра разом з його копією.'
              : '${songs.length} треків буде видалено з плеєра разом з їхніми копіями.',
        );
        if (ok) await lib.deleteSongs(ids);
      },
      danger: true,
    ),
  ];

  await showActions(
    context,
    position,
    actions,
    header: single == null
        ? Text(
            '${songs.length} треків',
            style: TextStyle(fontWeight: FontWeight.w700, color: c.text),
          )
        : Row(
            children: [
              Cover(single.coverFile, size: 48, radius: 6, seed: single.id),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      single.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text),
                    ),
                    Text(displayArtist(single), style: TextStyle(fontSize: 13, color: c.text2)),
                  ],
                ),
              ),
            ],
          ),
  );
}
