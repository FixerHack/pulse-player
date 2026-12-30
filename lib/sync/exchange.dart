import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../core/atomic_file.dart';
import '../core/paths.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import '../data/smart.dart';

/// Звідки брати файли треків і обкладинок під час злиття (архів або інший пристрій по мережі).
abstract class FileSource {
  /// Записати трек [hash].[ext] у [dest]. false — файлу немає.
  Future<bool> fetchSong(String hash, String ext, String dest);

  /// Записати обкладинку [name] у [dest].
  Future<bool> fetchCover(String name, String dest);
}

/// Джерело остаточно недоступне (зв'язок втрачено) — злиття треба зупинити, а не пропускати решту треків.
/// Уже отримані треки лишаються; повторна синхронізація продовжить з місця зупинки.
class TransferAborted implements Exception {
  const TransferAborted(this.message);
  final String message;
  @override
  String toString() => message;
}

class MergeStats {
  int added = 0;
  int updated = 0;
  int playlistsAdded = 0;
  int playlistsUpdated = 0;
  int smartAdded = 0;
  int history = 0;
  int failed = 0;

  @override
  String toString() => [
    'нових треків: $added',
    if (updated > 0) 'оновлено: $updated',
    if (playlistsAdded + playlistsUpdated > 0) 'плейлистів: ${playlistsAdded + playlistsUpdated}',
    if (failed > 0) 'не вдалося: $failed',
  ].join(' · ');
}

typedef Progress = void Function(String stage, int done, int total);

/// Опис бібліотеки для обміну між пристроями: однаковий для архіву й синхронізації.
class LibraryExchange {
  LibraryExchange(this.lib, this.settings);
  final Library lib;
  final Settings settings;

  static const format = 'pulse-library';
  static const version = 1;

  /// Налаштування, які мають сенс на будь-якому пристрої (без шляхів і розмірів вікна).
  static const portableSettings = [
    'themeMode',
    'accentFromCover',
    'tintBackground',
    'normalizeVolume',
    'eqEnabled',
    'eqGains',
    'eqPreset',
    'speed',
    'keepPitch',
    'waveformSeekbar',
    'videoOn',
    'fetchLyrics',
    'findReplacements',
    'downloadFormat',
  ];

  static int _ms(DateTime? d) => d?.millisecondsSinceEpoch ?? 0;
  static DateTime? _date(Object? v) => v is int && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  static String _ext(Song s) =>
      s.fileName.contains('.') ? s.fileName.substring(s.fileName.lastIndexOf('.') + 1) : s.format;

  // ---------------- Маніфест ----------------

  Future<Map<String, dynamic>> buildManifest({String device = ''}) async {
    final db = lib.db;
    final songs = await db.select(db.tracks).get();
    final byId = {for (final s in songs) s.id: s};
    final playlists = await db.select(db.playlists).get();
    final entries = await (db.select(
      db.playlistEntries,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
    final smart = await db.select(db.smartPlaylists).get();
    final history = await db.select(db.playHistory).get();
    final settingsJson = jsonDecode(
      await File(AppPaths.settingsFile()).readAsString().catchError((_) => '{}'),
    );
    return {
      'format': format,
      'version': version,
      'device': device,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
      'tracks': [
        for (final s in songs)
          {
            'h': s.fileHash,
            'ext': _ext(s),
            'size': s.fileSize,
            'title': s.title,
            'artist': s.artist,
            'album': s.album,
            'albumArtist': s.albumArtist,
            'genre': s.genre,
            'year': s.year,
            'trackNo': s.trackNo,
            'discNo': s.discNo,
            'durationMs': s.durationMs,
            'format': s.format,
            'bitrate': s.bitrate,
            'sampleRate': s.sampleRate,
            'cover': s.coverFile,
            'source': s.source,
            'addedAt': _ms(s.addedAt),
            'playCount': s.playCount,
            'lastPlayedAt': _ms(s.lastPlayedAt),
            'liked': s.liked,
            'lyrics': s.lyrics,
            'modifiedAt': _ms(s.modifiedAt ?? s.addedAt),
          },
      ],
      'playlists': [
        for (final p in playlists)
          {
            'name': p.name,
            'createdAt': _ms(p.createdAt),
            'updatedAt': _ms(p.updatedAt),
            'tracks': [
              for (final e in entries.where((e) => e.playlistId == p.id))
                if (byId[e.trackId] != null) byId[e.trackId]!.fileHash,
            ],
          },
      ],
      'smart': [
        for (final p in smart) {'name': p.name, 'rules': p.rules},
      ],
      'history': [
        for (final h in history)
          if (byId[h.trackId] != null)
            {'h': byId[h.trackId]!.fileHash, 'at': _ms(h.playedAt), 'ms': h.listenedMs},
      ],
      'settings': {
        if (settingsJson is Map)
          for (final k in portableSettings)
            if (settingsJson.containsKey(k)) k: settingsJson[k],
      },
    };
  }

  /// Хеші треків, яких немає в [manifest] (їх треба відправити на інший пристрій).
  Future<List<Song>> missingIn(Map<String, dynamic> manifest) async {
    final remote = {for (final t in (manifest['tracks'] as List? ?? const [])) (t as Map)['h'] as String};
    final songs = await lib.db.select(lib.db.tracks).get();
    return songs.where((s) => !remote.contains(s.fileHash)).toList();
  }

  // ---------------- Злиття ----------------

  /// Зливає чужу бібліотеку з цією. Нічого не видаляє: нові треки додаються,
  /// для наявних перемагає новіша зміна, лічильники прослуховувань беруться максимальні.
  Future<MergeStats> merge(
    Map<String, dynamic> m,
    FileSource source, {
    bool applySettings = false,
    Progress? progress,
  }) async {
    if (m['format'] != format) throw const FormatException('Це не бібліотека Pulse');
    final db = lib.db;
    final stats = MergeStats();
    final local = {for (final s in await db.select(db.tracks).get()) s.fileHash: s};
    final tracks = (m['tracks'] as List? ?? const []).cast<Map>();

    // 1) Треки
    var done = 0;
    for (final t in tracks) {
      progress?.call('Треки', done++, tracks.length);
      final hash = t['h'] as String;
      final ext = (t['ext'] as String?) ?? 'mp3';
      final remoteMod = (t['modifiedAt'] as int?) ?? (t['addedAt'] as int? ?? 0);
      final have = local[hash];
      try {
        // Назви файлів приходять ззовні — «..» чи шлях не має вивести за межі бібліотеки.
        if (!_hashRe.hasMatch(hash) || !_extRe.hasMatch(ext)) {
          throw const FormatException('Хибна назва файлу');
        }
        if (have == null) {
          final fileName = '$hash.$ext';
          final dest = AppPaths.song(fileName);
          if (!await File(dest).exists() && !await source.fetchSong(hash, ext, dest)) {
            stats.failed++;
            continue;
          }
          final cover = await _cover(t['cover'] as String?, source);
          final id = await lib.insertSong(
            TracksCompanion.insert(
              title: (t['title'] as String?) ?? hash,
              artist: Value((t['artist'] as String?) ?? ''),
              album: Value((t['album'] as String?) ?? ''),
              albumArtist: Value((t['albumArtist'] as String?) ?? ''),
              genre: Value((t['genre'] as String?) ?? ''),
              year: Value(t['year'] as int?),
              trackNo: Value(t['trackNo'] as int?),
              discNo: Value(t['discNo'] as int?),
              durationMs: Value((t['durationMs'] as int?) ?? 0),
              fileName: fileName,
              fileHash: hash,
              fileSize: (t['size'] as int?) ?? await File(dest).length(),
              format: (t['format'] as String?) ?? ext,
              bitrate: Value(t['bitrate'] as int?),
              sampleRate: Value(t['sampleRate'] as int?),
              coverFile: Value(cover),
              source: Value(t['source'] as String?),
              addedAt: _date(t['addedAt']) ?? DateTime.now(),
              playCount: Value((t['playCount'] as int?) ?? 0),
              lastPlayedAt: Value(_date(t['lastPlayedAt'])),
              liked: Value((t['liked'] as bool?) ?? false),
              lyrics: Value(t['lyrics'] as String?),
              modifiedAt: Value(_date(remoteMod)),
            ),
          );
          local[hash] = (await (db.select(db.tracks)..where((x) => x.id.equals(id))).getSingle());
          stats.added++;
        } else {
          final localMod = _ms(have.modifiedAt ?? have.addedAt);
          final newer = remoteMod > localMod;
          final remotePlays = (t['playCount'] as int?) ?? 0;
          final remoteLast = (t['lastPlayedAt'] as int?) ?? 0;
          String? cover;
          if ((newer || have.coverFile == null) && t['cover'] != null && t['cover'] != have.coverFile) {
            cover = await _cover(t['cover'] as String?, source);
          }
          final changes = TracksCompanion(
            title: newer ? Value((t['title'] as String?) ?? have.title) : const Value.absent(),
            artist: newer ? Value((t['artist'] as String?) ?? '') : const Value.absent(),
            album: newer ? Value((t['album'] as String?) ?? '') : const Value.absent(),
            albumArtist: newer ? Value((t['albumArtist'] as String?) ?? '') : const Value.absent(),
            genre: newer ? Value((t['genre'] as String?) ?? '') : const Value.absent(),
            year: newer ? Value(t['year'] as int?) : const Value.absent(),
            trackNo: newer ? Value(t['trackNo'] as int?) : const Value.absent(),
            discNo: newer ? Value(t['discNo'] as int?) : const Value.absent(),
            liked: newer ? Value((t['liked'] as bool?) ?? have.liked) : const Value.absent(),
            // Порожнє заповнюємо завжди, наявне — лише новішим.
            lyrics: (t['lyrics'] as String? ?? '').isNotEmpty && (newer || (have.lyrics ?? '').isEmpty)
                ? Value(t['lyrics'] as String?)
                : const Value.absent(),
            coverFile: cover != null ? Value(cover) : const Value.absent(),
            modifiedAt: newer ? Value(_date(remoteMod)) : const Value.absent(),
            playCount: remotePlays > have.playCount ? Value(remotePlays) : const Value.absent(),
            lastPlayedAt: remoteLast > _ms(have.lastPlayedAt)
                ? Value(_date(remoteLast))
                : const Value.absent(),
          );
          if (changes.toColumns(false).isNotEmpty) {
            await lib.patchSong(have.id, changes);
            if (newer) stats.updated++;
          }
        }
      } on TransferAborted {
        rethrow;
      } catch (e) {
        debugPrint('merge track $hash failed: $e');
        stats.failed++;
      }
    }

    final idOf = <String, int>{for (final s in await db.select(db.tracks).get()) s.fileHash: s.id};

    // 2) Плейлисти: за назвою; якщо чужий новіший — його вміст замінює наш.
    progress?.call('Плейлисти', 0, 1);
    final localPl = {for (final p in await db.select(db.playlists).get()) p.name.toLowerCase(): p};
    for (final p in (m['playlists'] as List? ?? const []).cast<Map>()) {
      final name = (p['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;
      final hashes = p['tracks'] as List? ?? const [];
      final ids = [
        for (final h in hashes)
          if (idOf[h] != null) idOf[h]!,
      ];
      // Бракує треків — не заміняємо повний список коротшим і лишаємо позначку старішою,
      // щоб наступна синхронізація доповнила плейлист.
      final partial = ids.length < hashes.length;
      var updated = _date(p['updatedAt']) ?? DateTime.now();
      if (partial) updated = updated.subtract(const Duration(seconds: 1));
      final existing = localPl[name.toLowerCase()];
      if (existing == null) {
        final pid = await db
            .into(db.playlists)
            .insert(
              PlaylistsCompanion.insert(
                name: name,
                createdAt: _date(p['createdAt']) ?? updated,
                updatedAt: updated,
              ),
            );
        await _setEntries(pid, ids);
        stats.playlistsAdded++;
      } else if (!partial && updated.isAfter(existing.updatedAt)) {
        await _setEntries(existing.id, ids);
        await (db.update(
          db.playlists,
        )..where((x) => x.id.equals(existing.id))).write(PlaylistsCompanion(updatedAt: Value(updated)));
        stats.playlistsUpdated++;
      }
    }

    // 3) Розумні плейлисти — додаємо ті, яких немає (за назвою).
    final localSmart = {for (final p in await db.select(db.smartPlaylists).get()) p.name.toLowerCase()};
    for (final p in (m['smart'] as List? ?? const []).cast<Map>()) {
      final name = (p['name'] as String?)?.trim() ?? '';
      if (name.isEmpty || localSmart.contains(name.toLowerCase())) continue;
      await lib.createSmartPlaylist(name, SmartRules.parse((p['rules'] as String?) ?? '{}'));
      stats.smartAdded++;
    }

    // 4) Історія прослуховувань — об'єднання без дублів.
    progress?.call('Статистика', 0, 1);
    final byIdHash = {for (final e in idOf.entries) e.value: e.key};
    final seen = {
      for (final h in await db.select(db.playHistory).get()) '${byIdHash[h.trackId]}|${_ms(h.playedAt)}',
    };
    final newHistory = <PlayHistoryCompanion>[];
    for (final h in (m['history'] as List? ?? const []).cast<Map>()) {
      final id = idOf[h['h']];
      final at = h['at'] as int?;
      if (id == null || at == null || !seen.add('${h['h']}|$at')) continue;
      newHistory.add(
        PlayHistoryCompanion.insert(
          trackId: id,
          playedAt: DateTime.fromMillisecondsSinceEpoch(at),
          listenedMs: (h['ms'] as int?) ?? 0,
        ),
      );
    }
    if (newHistory.isNotEmpty) {
      await db.batch((b) => b.insertAll(db.playHistory, newHistory));
      stats.history = newHistory.length;
    }

    // 5) Налаштування (за бажанням).
    if (applySettings && m['settings'] is Map) {
      await _applySettings((m['settings'] as Map).cast<String, dynamic>());
    }

    progress?.call('Готово', 1, 1);
    return stats;
  }

  static final _hashRe = RegExp(r'^[0-9a-f]{40}$');
  static final _extRe = RegExp(r'^[a-z0-9]{1,5}$');
  static final _coverRe = RegExp(r'^\w[\w.\-]{0,119}$');

  Future<String?> _cover(String? name, FileSource source) async {
    if (name == null || !_coverRe.hasMatch(name) || name.contains('..')) return null;
    final dest = AppPaths.cover(name)!;
    if (await File(dest).exists()) return name;
    return await source.fetchCover(name, dest) ? name : null;
  }

  Future<void> _setEntries(int pid, List<int> ids) async {
    final db = lib.db;
    await db.transaction(() async {
      await (db.delete(db.playlistEntries)..where((t) => t.playlistId.equals(pid))).go();
      await db.batch((b) {
        b.insertAll(db.playlistEntries, [
          for (var i = 0; i < ids.length; i++)
            PlaylistEntriesCompanion.insert(playlistId: pid, trackId: ids[i], position: i),
        ]);
      });
    });
  }

  /// Застосовує перенесені налаштування через звичайний JSON-формат Settings.
  Future<void> _applySettings(Map<String, dynamic> s) async {
    final f = File(AppPaths.settingsFile());
    final cur = await f.exists()
        ? (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    for (final k in portableSettings) {
      if (s.containsKey(k)) cur[k] = s[k];
    }
    await writeAtomic(f.path, const JsonEncoder.withIndent('  ').convert(cur));
    await settings.load();
    settings.update((_) {});
  }
}
