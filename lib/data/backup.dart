import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../import/importer.dart';
import 'db.dart';
import 'library.dart';

/// M3U-плейлисти (імпорт і експорт).
class Backup {
  Backup._();

  // ---------- M3U ----------

  static Future<void> exportM3u(Library lib, int playlistId, String path) async {
    final songs = lib.playlistSongs(playlistId);
    await exportSongsM3u(songs, path);
  }

  static Future<void> exportSongsM3u(List<Song> songs, String path) async {
    final b = StringBuffer('#EXTM3U\n');
    for (final s in songs) {
      b.writeln('#EXTINF:${(s.durationMs / 1000).round()},${displayArtist(s)} - ${s.title}');
      b.writeln(AppPaths.song(s.fileName));
    }
    // UTF-8 з BOM — так M3U коректно читають більшість плеєрів на Windows.
    await File(path).writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(b.toString())]);
  }

  /// Імпортує файли з M3U у бібліотеку й створює з них плейлист. Повертає id плейлиста.
  static Future<int?> importM3u(Library lib, Importer importer, String path) async {
    final dir = p.dirname(path);
    final text = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
    final files = <String>[];
    for (var line in text.split(RegExp(r'\r?\n'))) {
      line = line.replaceAll('﻿', '').trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('file:///')) line = Uri.parse(line).toFilePath(windows: true);
      if (line.contains('://')) continue; // потокові посилання не підтримуємо
      final full = p.isAbsolute(line) ? line : p.normalize(p.join(dir, line));
      if (File(full).existsSync() && isAudioFile(full)) files.add(full);
    }
    if (files.isEmpty) return null;
    final r = await importer.importPaths(files, keepOrder: true);
    if (r.ids.isEmpty) return null;
    return lib.createPlaylist(p.basenameWithoutExtension(path), r.ids);
  }
}
