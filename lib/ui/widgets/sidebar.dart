import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../data/backup.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../pages/smart_page.dart';
import '../theme.dart';
import 'common.dart';
import 'track_list.dart';

class Sidebar extends StatelessWidget {
  const Sidebar({super.key, required this.onImport});
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      width: 232,
      color: c.sidebar,
      child: ListenableBuilder(
        listenable: Listenable.merge([app.nav, app.library, app.importer, app.downloader, app.tools, app.guests, app.partyEngine]),
        builder: (context, _) {
          final r = app.nav.current;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 44), // місце під заголовок вікна
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 16, 18),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [c.accent, Color.lerp(c.accent, Colors.white, 0.35)!],
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.graphic_eq_rounded, size: 17, color: c.onAccent),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Pulse',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: c.text,
                      ),
                    ),
                  ],
                ),
              ),
              _NavItem(Icons.home_rounded, 'Головна', r is HomeRoute, () => app.nav.go(const HomeRoute())),
              _NavItem(
                Icons.music_note_rounded,
                'Треки',
                r is TracksRoute,
                () => app.nav.go(const TracksRoute()),
              ),
              _NavItem(
                Icons.album_rounded,
                'Альбоми',
                r is AlbumsRoute || r is AlbumRoute,
                () => app.nav.go(const AlbumsRoute()),
              ),
              _NavItem(
                Icons.person_rounded,
                'Виконавці',
                r is ArtistsRoute || r is ArtistRoute,
                () => app.nav.go(const ArtistsRoute()),
              ),
              _NavItem(
                Icons.favorite_rounded,
                'Улюблені',
                r is LikedRoute,
                () => app.nav.go(const LikedRoute()),
              ),
              _NavItem(
                Icons.download_rounded,
                'Завантаження',
                r is DownloadsRoute,
                () => app.nav.go(const DownloadsRoute()),
                badge: app.downloader.activeCount > 0 ? '${app.downloader.activeCount}' : null,
              ),
              _NavItem(
                Icons.insights_rounded,
                'Статистика',
                r is StatsRoute,
                () => app.nav.go(const StatsRoute()),
              ),
              _NavItem(
                Icons.celebration_rounded,
                'Party Mode',
                r is PartyRoute || r is PartySetRoute || r is PartyLiveRoute,
                () => app.nav.go(app.partyEngine.running ? const PartyLiveRoute() : const PartyRoute()),
                badge: app.guests.pending.isNotEmpty ? '${app.guests.pending.length}' : (app.partyEngine.running ? 'LIVE' : null),
              ),
              _NavItem(
                Icons.sync_rounded,
                'Синхронізація',
                r is SyncRoute,
                () => app.nav.go(const SyncRoute()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 10, 6),
                child: Row(
                  children: [
                    Text(
                      'ПЛЕЙЛИСТИ',
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w600,
                        color: c.text3,
                      ),
                    ),
                    const Spacer(),
                    IconBtn(
                      Icons.add_rounded,
                      size: 18,
                      box: 28,
                      tooltip: 'Новий плейлист',
                      onTap: () => _newPlaylistMenu(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: app.library.playlists.isEmpty && app.library.smartPlaylists.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
                        child: Text(
                          'Створіть плейлист кнопкою «+» або перетягніть сюди треки.',
                          style: TextStyle(fontSize: 12, color: c.text3, height: 1.4),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 8),
                        children: [
                          for (final sp in app.library.smartPlaylists)
                            _SmartItem(
                              id: sp.id,
                              name: sp.name,
                              selected: r is SmartPlaylistRoute && r.id == sp.id,
                            ),
                          if (app.library.smartPlaylists.isNotEmpty && app.library.playlists.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
                              child: Divider(color: c.border, height: 1),
                            ),
                          for (final pl in app.library.playlists)
                            _PlaylistItem(
                              id: pl.id,
                              name: pl.name,
                              count: app.library.entries[pl.id]?.length ?? 0,
                              selected: r is PlaylistRoute && r.id == pl.id,
                            ),
                        ],
                      ),
              ),
              // Нова плейлист-ціль для перетягування.
              _NewPlaylistDrop(),
              if (app.importer.busy) _ImportProgress(),
              if (app.tools.status != null) _ToolsProgress(),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: _NavItem(
                        Icons.add_circle_outline_rounded,
                        'Додати музику',
                        false,
                        onImport,
                        dense: true,
                      ),
                    ),
                    IconBtn(
                      Icons.settings_outlined,
                      size: 19,
                      tooltip: 'Налаштування',
                      active: r is SettingsRoute,
                      onTap: () => app.nav.go(const SettingsRoute()),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(this.icon, this.label, this.selected, this.onTap, {this.badge, this.dense = false});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: dense ? 0 : 10, vertical: 1),
      child: HoverBox(
        onTap: onTap,
        selected: false,
        builder: (context, hover) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? c.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(icon, size: 19, color: selected ? c.accent : (hover ? c.text : c.text2)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected || hover ? c.text : c.text2,
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    badge!,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.onAccent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistItem extends StatelessWidget {
  const _PlaylistItem({required this.id, required this.name, required this.count, required this.selected});
  final int id;
  final String name;
  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DragTarget<DraggedTracks>(
      onAcceptWithDetails: (d) async {
        await app.library.addToPlaylist(id, d.data.ids);
        if (context.mounted) toast(context, 'Додано в «$name»');
      },
      builder: (context, candidate, _) {
        final over = candidate.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
          child: HoverBox(
            onTap: () => app.nav.go(PlaylistRoute(id)),
            onSecondaryTapDown: (d) => _menu(context, d.globalPosition),
            builder: (context, hover) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: over
                    ? c.accent.withValues(alpha: 0.2)
                    : selected
                    ? c.hover
                    : Colors.transparent,
                border: over ? Border.all(color: c.accent) : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.queue_music_rounded, size: 17, color: selected ? c.accent : c.text3),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected || hover ? c.text : c.text2,
                      ),
                    ),
                  ),
                  if (hover) Text('$count', style: TextStyle(fontSize: 11, color: c.text3)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _menu(BuildContext context, Offset pos) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
      items: const [
        PopupMenuItem(value: 'play', height: 36, child: Text('Відтворити')),
        PopupMenuItem(value: 'shuffle', height: 36, child: Text('Перемішати')),
        PopupMenuItem(value: 'rename', height: 36, child: Text('Перейменувати…')),
        PopupMenuItem(value: 'delete', height: 36, child: Text('Видалити…')),
      ],
    );
    if (!context.mounted) return;
    final ids = app.library.playlistSongs(id).map((s) => s.id).toList();
    switch (v) {
      case 'play':
        app.player.playSongs(ids, shuffled: false);
      case 'shuffle':
        app.player.playSongs(ids, shuffled: true);
      case 'rename':
        final n = await promptText(context, title: 'Перейменувати плейлист', initial: name);
        if (n != null) await app.library.renamePlaylist(id, n);
      case 'delete':
        if (await confirm(
          context,
          title: 'Видалити плейлист?',
          text: '«$name» буде видалено. Самі треки залишаться в бібліотеці.',
        )) {
          if (app.nav.current is PlaylistRoute && (app.nav.current as PlaylistRoute).id == id) {
            app.nav.go(const HomeRoute());
          }
          await app.library.deletePlaylist(id);
        }
    }
  }
}

class _NewPlaylistDrop extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DragTarget<DraggedTracks>(
      onAcceptWithDetails: (d) async {
        final name = await promptText(context, title: 'Новий плейлист', hint: 'Назва', action: 'Створити');
        if (name == null) return;
        final id = await app.library.createPlaylist(name, d.data.ids);
        app.nav.go(PlaylistRoute(id));
      },
      builder: (context, candidate, _) {
        // Показуємо ціль тільки під час перетягування.
        final dragging = candidate.isNotEmpty;
        return AnimatedSize(
          duration: const Duration(milliseconds: 150),
          child: dragging
              ? Container(
                  margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                  height: 44,
                  decoration: BoxDecoration(
                    border: Border.all(color: c.accent),
                    borderRadius: BorderRadius.circular(8),
                    color: c.accent.withValues(alpha: 0.12),
                  ),
                  child: Center(
                    child: Text(
                      '+ Новий плейлист',
                      style: TextStyle(color: c.accent, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity, height: 8),
        );
      },
    );
  }
}

class _ImportProgress extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final i = app.importer;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Імпорт ${i.done} / ${i.total}',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.text),
          ),
          const SizedBox(height: 3),
          Text(
            i.current,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: c.text3),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: i.total == 0 ? null : i.done / i.total,
              minHeight: 3,
              color: c.accent,
              backgroundColor: c.surface2,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolsProgress extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = app.tools;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.status ?? '', style: TextStyle(fontSize: 12, color: c.text)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: t.progress,
              minHeight: 3,
              color: c.accent,
              backgroundColor: c.surface2,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _newPlaylistMenu(BuildContext context) async {
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final pos = box == null ? const Offset(200, 300) : box.localToGlobal(Offset(box.size.width - 40, 380));
  final v = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
    items: const [
      PopupMenuItem(value: 'plain', height: 36, child: Text('Новий плейлист')),
      PopupMenuItem(value: 'smart', height: 36, child: Text('Новий розумний плейлист…')),
      PopupMenuItem(value: 'm3u', height: 36, child: Text('Імпорт з M3U…')),
    ],
  );
  if (!context.mounted) return;
  switch (v) {
    case 'plain':
      final name = await promptText(context, title: 'Новий плейлист', hint: 'Назва', action: 'Створити');
      if (name == null) return;
      final id = await app.library.createPlaylist(name);
      app.nav.go(PlaylistRoute(id));
    case 'smart':
      await editSmartPlaylist(context, null);
    case 'm3u':
      final f = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Плейлисти', extensions: ['m3u', 'm3u8']),
        ],
      );
      if (f == null) return;
      final id = await Backup.importM3u(app.library, app.importer, f.path);
      if (!context.mounted) return;
      if (id == null) {
        toast(context, 'У плейлисті не знайдено доступних аудіофайлів');
      } else {
        app.nav.go(PlaylistRoute(id));
      }
  }
}

class _SmartItem extends StatelessWidget {
  const _SmartItem({required this.id, required this.name, required this.selected});
  final int id;
  final String name;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
      child: HoverBox(
        onTap: () => app.nav.go(SmartPlaylistRoute(id)),
        builder: (context, hover) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? c.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: selected ? c.accent : c.text3),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected || hover ? c.text : c.text2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
