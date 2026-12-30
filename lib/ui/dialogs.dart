import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../analysis/dsp.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../data/backup.dart';
import '../data/db.dart';
import '../data/library.dart';
import '../services.dart';
import 'nav.dart';
import 'theme.dart';
import 'widgets/common.dart';

class _DialogFrame extends StatelessWidget {
  const _DialogFrame({required this.title, required this.child, required this.actions, this.width = 420});
  final String title;
  final Widget child;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isCompact(context) ? 16 : 40, vertical: 24),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: EdgeInsets.all(isCompact(context) ? 18 : 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
              ),
              const SizedBox(height: 18),
              Flexible(child: child),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    actions[i],
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String action = 'Зберегти',
}) {
  final ctl = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      void submit() {
        final v = ctl.text.trim();
        if (v.isNotEmpty) Navigator.pop(ctx, v);
      }

      return _DialogFrame(
        title: title,
        actions: [
          PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx)),
          PillButton(label: action, primary: true, onTap: submit),
        ],
        child: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (_) => submit(),
        ),
      );
    },
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  String action = 'Видалити',
  bool danger = true,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => _DialogFrame(
      title: title,
      actions: [
        PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx, false)),
        PillButton(label: action, primary: true, onTap: () => Navigator.pop(ctx, true)),
      ],
      child: Text(text, style: TextStyle(color: ctx.c.text2, fontSize: 13, height: 1.45)),
    ),
  );
  return r ?? false;
}

/// Вибір плейлиста (або створення нового) для додавання треків.
Future<void> addToPlaylistDialog(BuildContext context, List<int> trackIds) async {
  if (trackIds.isEmpty) return;
  final lib = app.library;
  final result = await showDialog<Object>(
    context: context,
    builder: (ctx) {
      final c = ctx.c;
      return _DialogFrame(
        title: 'Додати в плейлист',
        actions: [PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx))],
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: ListView(
            shrinkWrap: true,
            children: [
              HoverBox(
                onTap: () => Navigator.pop(ctx, 'new'),
                builder: (_, _) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.add_rounded, color: c.accent, size: 20),
                      const SizedBox(width: 10),
                      Text(
                        'Новий плейлист',
                        style: TextStyle(color: c.accent, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
              for (final pl in lib.playlists)
                HoverBox(
                  onTap: () => Navigator.pop(ctx, pl.id),
                  builder: (_, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      children: [
                        Icon(Icons.queue_music_rounded, color: c.text2, size: 20),
                        const SizedBox(width: 10),
                        Expanded(child: Text(pl.name, overflow: TextOverflow.ellipsis)),
                        Text(
                          '${lib.entries[pl.id]?.length ?? 0}',
                          style: TextStyle(color: c.text3, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted || result == null) return;
  if (result == 'new') {
    final name = await promptText(context, title: 'Новий плейлист', hint: 'Назва', action: 'Створити');
    if (name == null) return;
    await lib.createPlaylist(name, trackIds);
    if (context.mounted) toast(context, 'Створено плейлист «$name»');
  } else if (result is int) {
    await lib.addToPlaylist(result, trackIds);
    final name = lib.playlists.firstWhere((p) => p.id == result).name;
    if (context.mounted) toast(context, 'Додано в «$name»');
  }
}

Future<String?> pickCoverImage(String baseName) async {
  final f = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Зображення', extensions: ['jpg', 'jpeg', 'png', 'webp']),
    ],
  );
  if (f == null) return null;
  final ext = p.extension(f.path).toLowerCase().replaceFirst('.', '');
  final name = '${baseName}_${DateTime.now().millisecondsSinceEpoch}.$ext';
  await File(f.path).copy(AppPaths.cover(name)!);
  return name;
}

/// Редагування тегів одного треку.
Future<void> editSongDialog(BuildContext context, Song s) async {
  await showDialog(
    context: context,
    builder: (_) => _EditSongDialog(song: s),
  );
}

class _EditSongDialog extends StatefulWidget {
  const _EditSongDialog({required this.song});
  final Song song;

  @override
  State<_EditSongDialog> createState() => _EditSongDialogState();
}

class _EditSongDialogState extends State<_EditSongDialog> {
  late final title = TextEditingController(text: widget.song.title);
  late final artist = TextEditingController(text: widget.song.artist);
  late final album = TextEditingController(text: widget.song.album);
  late final albumArtist = TextEditingController(text: widget.song.albumArtist);
  late final genre = TextEditingController(text: widget.song.genre);
  late final year = TextEditingController(text: widget.song.year?.toString() ?? '');
  late final trackNo = TextEditingController(text: widget.song.trackNo?.toString() ?? '');
  late final discNo = TextEditingController(text: widget.song.discNo?.toString() ?? '');
  late String? coverFile = widget.song.coverFile;

  @override
  void dispose() {
    for (final c in [title, artist, album, albumArtist, genre, year, trackNo, discNo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (title.text.trim().isEmpty) return;
    await app.library.editSong(
      widget.song.id,
      SongEdit(
        title: title.text,
        artist: artist.text,
        album: album.text,
        albumArtist: albumArtist.text,
        genre: genre.text,
        year: int.tryParse(year.text.trim()),
        trackNo: int.tryParse(trackNo.text.trim()),
        discNo: int.tryParse(discNo.text.trim()),
      ),
    );
    if (coverFile != widget.song.coverFile) await app.library.setCover(widget.song.id, coverFile);
    if (mounted) Navigator.pop(context);
  }

  Widget _field(String label, TextEditingController ctl, {bool number = false, bool autofocus = false}) =>
      TextField(
        controller: ctl,
        autofocus: autofocus,
        decoration: InputDecoration(labelText: label),
        keyboardType: number ? TextInputType.number : null,
        inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
        onSubmitted: (_) => _save(),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final compact = isCompact(context);
    return _DialogFrame(
      title: 'Редагувати трек',
      width: 560,
      actions: [
        PillButton(label: 'Скасувати', onTap: () => Navigator.pop(context)),
        PillButton(label: 'Зберегти', primary: true, onTap: _save),
      ],
      child: SingleChildScrollView(
        // Телефон: обкладинка над полями, інакше на них лишається пів екрана.
        child: Flex(
          direction: compact ? Axis.vertical : Axis.horizontal,
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                Cover(coverFile, size: compact ? 110 : 140, radius: 10, seed: widget.song.id),
                const SizedBox(height: 10),
                PillButton(
                  label: 'Змінити',
                  icon: Icons.image_outlined,
                  onTap: () async {
                    final f = await pickCoverImage(widget.song.fileHash);
                    if (f != null) setState(() => coverFile = f);
                  },
                ),
              ],
            ),
            const SizedBox(width: 20, height: 16),
            Flexible(
              fit: compact ? FlexFit.loose : FlexFit.tight,
              child: Column(
                children: [
                  _field('Назва', title, autofocus: !compact),
                  const SizedBox(height: 10),
                  _field('Виконавець', artist),
                  const SizedBox(height: 10),
                  _field('Альбом', album),
                  const SizedBox(height: 10),
                  _field('Виконавець альбому', albumArtist),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(flex: 2, child: _field('Жанр', genre)),
                      const SizedBox(width: 10),
                      Expanded(child: _field('Рік', year, number: true)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _field('№ треку', trackNo, number: true)),
                      const SizedBox(width: 10),
                      Expanded(child: _field('№ диска', discNo, number: true)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${widget.song.format.toUpperCase()}'
                      '${widget.song.bitrate != null ? ' · ${widget.song.bitrate! ~/ 1000} kbps' : ''}'
                      '${widget.song.sampleRate != null ? ' · ${(widget.song.sampleRate! / 1000).toStringAsFixed(1)} kHz' : ''}'
                      '${widget.song.bpm != null ? ' · ${widget.song.bpm!.round()} BPM' : ''}'
                      '${widget.song.musicalKey != null ? ' · ${widget.song.musicalKey} (${camelotToName(widget.song.musicalKey!)})' : ''}'
                      ' · відтворено ${widget.song.playCount}×',
                      style: TextStyle(color: c.text3, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Масове редагування: порожнє поле = не змінювати.
Future<void> bulkEditDialog(BuildContext context, List<int> ids) async {
  final artist = TextEditingController();
  final album = TextEditingController();
  final albumArtist = TextEditingController();
  final genre = TextEditingController();
  final year = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => _DialogFrame(
      title: 'Редагувати ${ids.length} треків',
      actions: [
        PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx, false)),
        PillButton(label: 'Зберегти', primary: true, onTap: () => Navigator.pop(ctx, true)),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Заповніть лише ті поля, які треба змінити.',
              style: TextStyle(color: ctx.c.text2, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: artist,
              decoration: const InputDecoration(labelText: 'Виконавець'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: album,
              decoration: const InputDecoration(labelText: 'Альбом'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: albumArtist,
              decoration: const InputDecoration(labelText: 'Виконавець альбому'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: genre,
                    decoration: const InputDecoration(labelText: 'Жанр'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: year,
                    decoration: const InputDecoration(labelText: 'Рік'),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (ok != true) return;
  String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
  for (final id in ids) {
    final s = app.library.byId[id];
    if (s == null) continue;
    await app.library.editSong(
      id,
      SongEdit(
        title: s.title,
        artist: v(artist) ?? s.artist,
        album: v(album) ?? s.album,
        albumArtist: v(albumArtist) ?? s.albumArtist,
        genre: v(genre) ?? s.genre,
        year: int.tryParse(year.text.trim()) ?? s.year,
        trackNo: s.trackNo,
        discNo: s.discNo,
      ),
    );
  }
}

Future<void> renameAlbumDialog(BuildContext context, Album album) async {
  final name = TextEditingController(text: album.name);
  final artist = TextEditingController(text: album.artist);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => _DialogFrame(
      title: 'Перейменувати альбом',
      actions: [
        PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx, false)),
        PillButton(label: 'Зберегти', primary: true, onTap: () => Navigator.pop(ctx, true)),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Назва альбому'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: artist,
            decoration: const InputDecoration(labelText: 'Виконавець альбому'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
        ],
      ),
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return;
  await app.library.renameAlbum(album, name.text, artist.text);
  // Відкриваємо альбом під новою назвою.
  app.nav.go(
    artist.text.trim().isEmpty
        ? const AlbumsRoute()
        : AlbumRoute(Album.albumKey(name.text.trim(), artist.text.trim())),
  );
}

Future<void> renameArtistDialog(BuildContext context, String oldName) async {
  final name = await promptText(
    context,
    title: 'Перейменувати виконавця',
    initial: oldName,
    hint: 'Ім\'я виконавця',
  );
  if (name == null || name == oldName) return;
  await app.library.renameArtist(oldName, name);
  app.nav.go(ArtistRoute(name));
}

/// Зберегти список треків як M3U-плейлист (для інших плеєрів чи телефона).
Future<void> exportM3uDialog(BuildContext context, String name, List<Song> songs) async {
  final safe = name.replaceAll(RegExp(r'[\/:*?"<>|]'), '_');
  final loc = await getSaveLocation(
    suggestedName: '$safe.m3u8',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'M3U', extensions: ['m3u8', 'm3u']),
    ],
  );
  if (loc == null) return;
  await Backup.exportSongsM3u(songs, loc.path);
  if (context.mounted) toast(context, 'Плейлист експортовано');
}
