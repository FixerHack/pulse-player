import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../core/paths.dart';
import '../online/match.dart';
import 'db.dart';
import 'smart.dart';

/// Альбом, зібраний з треків бібліотеки.
class Album {
  Album(this.name, this.artist, this.songs);
  final String name;
  final String artist;
  final List<Song> songs;

  String? get coverFile => songs.firstWhere((s) => s.coverFile != null, orElse: () => songs.first).coverFile;
  int? get year => songs
      .map((s) => s.year)
      .whereType<int>()
      .where((y) => y > 0)
      .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
  String get key => albumKey(name, artist);

  static String albumKey(String name, String artist) => '${name.toLowerCase()}\u0000${artist.toLowerCase()}';
}

class Artist {
  Artist(this.name, this.songs);
  final String name;
  final List<Song> songs;
  String? get coverFile => songs.firstWhere((s) => s.coverFile != null, orElse: () => songs.first).coverFile;
}

/// Поля, які можна редагувати у треку.
class SongEdit {
  SongEdit({
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.genre,
    this.year,
    this.trackNo,
    this.discNo,
  });
  final String title, artist, album, albumArtist, genre;
  final int? year, trackNo, discNo;
}

String displayArtist(Song s) => s.artist.isEmpty ? 'Невідомий виконавець' : s.artist;
String displayAlbum(Song s) => s.album.isEmpty ? 'Без альбому' : s.album;
String albumArtistOf(Song s) => s.albumArtist.isNotEmpty ? s.albumArtist : s.artist;

/// Уся бібліотека в пам'яті + операції з БД.
/// Тисячі треків легко вміщуються в пам'ять, тож UI фільтрує/сортує локально.
class Library extends ChangeNotifier {
  Library(this.db);
  final AppDatabase db;

  List<Song> songs = [];
  Map<int, Song> byId = {};
  List<PlaylistRow> playlists = [];
  List<SmartPlaylistRow> smartPlaylists = [];
  Map<int, List<PlaylistEntry>> entries = {};
  bool loaded = false;

  List<Album>? _albums;
  List<Artist>? _artists;
  Map<String, Song>? _byHash;
  Map<String, int>? _bySource;
  Map<String, List<Song>>? _byName;

  final _subs = <StreamSubscription>[];

  Future<void> init() async {
    final songsReady = Completer<void>();
    _subs.add(
      (db.select(db.tracks)..orderBy([(t) => OrderingTerm.desc(t.addedAt), (t) => OrderingTerm.desc(t.id)]))
          .watch()
          .listen((rows) {
            songs = rows;
            byId = {for (final s in rows) s.id: s};
            _byHash = null;
            _bySource = null;
            _byName = null;
            _albums = null;
            _artists = null;
            loaded = true;
            if (!songsReady.isCompleted) songsReady.complete();
            notifyListeners();
          }),
    );
    _subs.add(
      (db.select(db.playlists)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).watch().listen((rows) {
        playlists = rows;
        notifyListeners();
      }),
    );
    _subs.add(
      (db.select(db.playlistEntries)..orderBy([(t) => OrderingTerm.asc(t.position)])).watch().listen((rows) {
        final m = <int, List<PlaylistEntry>>{};
        for (final e in rows) {
          (m[e.playlistId] ??= []).add(e);
        }
        entries = m;
        notifyListeners();
      }),
    );
    _subs.add(
      (db.select(db.smartPlaylists)..orderBy([(t) => OrderingTerm.asc(t.id)])).watch().listen((rows) {
        smartPlaylists = rows;
        notifyListeners();
      }),
    );
    await songsReady.future;
  }

  // ---------- Перегляди ----------

  List<Album> get albums => _albums ??= _buildAlbums();
  List<Artist> get artists => _artists ??= _buildArtists();

  List<Album> _buildAlbums() {
    final m = <String, List<Song>>{};
    final names = <String, (String, String)>{};
    for (final s in songs) {
      if (s.album.isEmpty) continue;
      final k = Album.albumKey(s.album, albumArtistOf(s));
      (m[k] ??= []).add(s);
      names[k] ??= (s.album, albumArtistOf(s));
    }
    final list = m.entries.map((e) {
      final tracks = [...e.value]..sort(compareAlbumOrder);
      return Album(names[e.key]!.$1, names[e.key]!.$2, tracks);
    }).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  List<Artist> _buildArtists() {
    final m = <String, List<Song>>{};
    final names = <String, String>{};
    for (final s in songs) {
      // Спільний трек («A, B feat. C») є в профілі кожного з виконавців.
      final parts = splitArtists(s.artist);
      for (final name in parts.isEmpty ? const [''] : parts) {
        final k = name.toLowerCase();
        final list = m[k] ??= [];
        if (list.isEmpty || !identical(list.last, s)) list.add(s);
        names[k] ??= name;
      }
    }
    return m.entries.map((e) => Artist(names[e.key]!, e.value)).toList()..sort((a, b) {
      if (a.name.isEmpty) return 1;
      if (b.name.isEmpty) return -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }

  static int compareAlbumOrder(Song a, Song b) {
    final d = (a.discNo ?? 1).compareTo(b.discNo ?? 1);
    if (d != 0) return d;
    final t = (a.trackNo ?? 9999).compareTo(b.trackNo ?? 9999);
    if (t != 0) return t;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  Album? findAlbum(String key) {
    for (final a in albums) {
      if (a.key == key) return a;
    }
    return null;
  }

  Artist? findArtist(String name) {
    final k = name.trim().toLowerCase();
    for (final a in artists) {
      if (a.name.toLowerCase() == k) return a;
    }
    // Старе посилання на «A, B» цілком — такі треки збираємо окремо.
    final exact = songs.where((s) => s.artist.toLowerCase() == k).toList();
    return exact.isEmpty || k.isEmpty ? null : Artist(name, exact);
  }

  List<Song> playlistSongs(int playlistId) => [
    for (final e in entries[playlistId] ?? const <PlaylistEntry>[])
      if (byId[e.trackId] != null) byId[e.trackId]!,
  ];

  Song? songByHash(String hash) => (_byHash ??= {for (final s in songs) s.fileHash: s})[hash];

  /// Трек, завантажений з цього посилання (для YouTube — з цього відео).
  int? idBySource(String url) {
    final map = _bySource ??= {
      for (final s in songs)
        if (sourceKey(s.source) case final String k) k: s.id,
    };
    final id = map[sourceKey(url)];
    return id != null && byId.containsKey(id) ? id : null;
  }

  /// Той самий трек за назвою й виконавцем (тривалість — з допуском).
  Song? findSame(String title, String artist, int? durationSec) {
    final t = normTitle(title);
    if (t.isEmpty) return null;
    if (_byName == null) {
      final map = _byName = <String, List<Song>>{};
      for (final s in songs) {
        (map[soundKey(normTitle(s.title))] ??= []).add(s);
      }
    }
    for (final s in _byName![soundKey(t)] ?? const <Song>[]) {
      if (!sameName(normTitle(s.title), t) || !sameName(firstArtist(s.artist), firstArtist(artist))) continue;
      if (!sameVariant(s.title, title)) continue;
      if (durationSec == null || s.durationMs == 0 || (s.durationMs ~/ 1000 - durationSec).abs() <= 8) {
        return s;
      }
    }
    return null;
  }

  // ---------- Треки ----------

  /// Додає трек. Він з'являється в пам'яті одразу — без перечитування всієї таблиці.
  Future<int> insertSong(TracksCompanion c) async {
    final cols = c.toColumns(false);
    final id = await db.customInsert(
      'INSERT INTO tracks (${cols.keys.map((k) => '"$k"').join(', ')}) '
      'VALUES (${List.filled(cols.length, '?').join(', ')})',
      variables: [for (final v in cols.values) v as Variable],
    );
    final s = await (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingle();
    if (!byId.containsKey(id)) {
      // Список упорядковано від найновіших (синхронізація додає й старі треки).
      final at = songs.indexWhere((o) => !o.addedAt.isAfter(s.addedAt));
      songs = [...songs]..insert(at < 0 ? songs.length : at, s);
      byId[id] = s;
      _byHash?[s.fileHash] = s;
      final key = sourceKey(s.source);
      if (key != null) _bySource?[key] = id;
      _byName = null;
      _albums = null;
      _artists = null;
      notifyListeners();
    }
    return id;
  }

  final _smartCache = <int, (String, List<Song>, List<Song>)>{};

  Timer? _quietTimer;

  void _changed() {
    _quietTimer?.cancel();
    _quietTimer = null;
    _albums = null;
    _artists = null;
    notifyListeners();
  }

  /// Змінює один трек у базі й у пам'яті.
  ///
  /// Звичайний `update` змусив би drift перечитати й розіслати всю таблицю на кожне
  /// прослуховування чи проаналізований трек — на тисячах треків це помітні підвисання.
  ///
  /// [quiet] — фонові дані (аналіз): екрани оновлюємо раз на кілька секунд, а не після кожного
  /// треку, бо інакше альбоми, виконавці й розумні плейлисти щоразу рахуються заново.
  Future<void> patchSong(int id, TracksCompanion c, {bool quiet = false}) async {
    final cols = c.toColumns(false);
    if (cols.isEmpty) return;
    await db.customUpdate(
      'UPDATE tracks SET ${cols.keys.map((k) => '"$k" = ?').join(', ')} WHERE id = ?',
      variables: [for (final v in cols.values) v as Variable, Variable<int>(id)],
    );
    final i = songs.indexWhere((s) => s.id == id);
    if (i < 0) return;
    final s = songs[i].copyWithCompanion(c);
    songs = [...songs]..[i] = s;
    byId[id] = s;
    _byHash?[s.fileHash] = s;
    if (c.title.present || c.artist.present || c.durationMs.present) _byName = null;
    if (quiet) {
      _quietTimer ??= Timer(const Duration(seconds: 4), _changed);
    } else {
      _changed();
    }
  }

  Future<void> setLiked(int id, bool liked) =>
      patchSong(id, TracksCompanion(liked: Value(liked), modifiedAt: Value(DateTime.now())));

  Future<void> markPlayed(int id) async {
    final s = byId[id];
    if (s == null) return;
    await patchSong(
      id,
      TracksCompanion(playCount: Value(s.playCount + 1), lastPlayedAt: Value(DateTime.now())),
    );
  }

  Future<void> setDuration(int id, int ms) => patchSong(id, TracksCompanion(durationMs: Value(ms)));

  Future<void> editSong(int id, SongEdit e) => patchSong(
    id,
    TracksCompanion(
      title: Value(e.title.trim()),
      artist: Value(e.artist.trim()),
      album: Value(e.album.trim()),
      albumArtist: Value(e.albumArtist.trim()),
      genre: Value(e.genre.trim()),
      year: Value(e.year),
      trackNo: Value(e.trackNo),
      discNo: Value(e.discNo),
      modifiedAt: Value(DateTime.now()),
    ),
  );

  /// [auto] — знайдено автоматично: це не правка користувача, тож під час синхронізації
  /// вона не повинна перемагати справжні зміни на іншому пристрої.
  Future<void> setCover(int id, String? coverFile, {bool auto = false}) => patchSong(
    id,
    TracksCompanion(
      coverFile: Value(coverFile),
      modifiedAt: auto ? const Value.absent() : Value(DateTime.now()),
    ),
  );

  /// Перейменування альбому: змінює назву (і, за бажанням, виконавця) у всіх його треках.
  Future<void> renameAlbum(Album album, String newName, String newArtist) async {
    await db.transaction(() async {
      for (final s in album.songs) {
        await (db.update(db.tracks)..where((t) => t.id.equals(s.id))).write(
          TracksCompanion(
            album: Value(newName.trim()),
            albumArtist: Value(newArtist.trim()),
            modifiedAt: Value(DateTime.now()),
          ),
        );
      }
    });
  }

  /// Перейменування виконавця в усіх треках (і в полі «виконавець альбому»).
  Future<void> renameArtist(String oldName, String newName) async {
    final old = oldName.trim().toLowerCase();
    if (old.isEmpty || newName.trim().isEmpty) return;
    // У спільних треках міняємо лише потрібного виконавця, решту рядка не чіпаємо.
    String? renamed(String field) {
      if (field.toLowerCase() == old) return newName.trim();
      if (!splitArtists(field).any((n) => n.toLowerCase() == old)) return null;
      return field.replaceFirst(
        RegExp(
          '(?<![\\p{L}\\p{N}])${RegExp.escape(oldName.trim())}(?![\\p{L}\\p{N}])',
          caseSensitive: false,
          unicode: true,
        ),
        newName.trim(),
      );
    }

    await db.transaction(() async {
      for (final s in songs) {
        final a = renamed(s.artist), aa = renamed(s.albumArtist);
        if (a == null && aa == null) continue;
        await (db.update(db.tracks)..where((t) => t.id.equals(s.id))).write(
          TracksCompanion(
            artist: a != null ? Value(a) : const Value.absent(),
            albumArtist: aa != null ? Value(aa) : const Value.absent(),
            modifiedAt: Value(DateTime.now()),
          ),
        );
      }
    });
  }

  /// Видаляє треки з бібліотеки разом з їхніми файлами в songs/covers.
  Future<void> deleteSongs(Iterable<int> ids) async {
    final list = ids.map((i) => byId[i]).whereType<Song>().toList();
    await db.transaction(() async {
      for (final s in list) {
        await (db.delete(db.tracks)..where((t) => t.id.equals(s.id))).go();
      }
    });
    for (final s in list) {
      await _tryDelete(AppPaths.song(s.fileName));
      await _tryDelete(AppPaths.waveFile(s.fileHash));
      await _tryDelete(AppPaths.specFile(s.fileHash));
      final c = AppPaths.cover(s.coverFile);
      if (c != null && !songs.any((o) => o.id != s.id && o.coverFile == s.coverFile)) {
        await _tryDelete(c);
      }
    }
  }

  /// Ставить треку [id] файл, обкладинку й джерело треку [freshId], а той прибирає.
  /// Плейлисти, «улюблене», історія та назва лишаються, бо запис у бібліотеці той самий.
  Future<void> replaceAudio(int id, int freshId) async {
    final old = byId[id], fresh = byId[freshId];
    if (old == null || fresh == null || id == freshId) return;
    await db.transaction(() async {
      await (db.delete(db.tracks)..where((t) => t.id.equals(freshId))).go();
      await patchSong(
        id,
        TracksCompanion(
          artist: Value(old.artist.isEmpty ? fresh.artist : old.artist),
          album: Value(old.album.isEmpty ? fresh.album : old.album),
          year: Value(old.year ?? fresh.year),
          durationMs: Value(fresh.durationMs),
          fileName: Value(fresh.fileName),
          fileHash: Value(fresh.fileHash),
          fileSize: Value(fresh.fileSize),
          format: Value(fresh.format),
          bitrate: Value(fresh.bitrate),
          sampleRate: Value(fresh.sampleRate),
          coverFile: Value(fresh.coverFile ?? old.coverFile),
          source: Value(fresh.source),
          bpm: Value(fresh.bpm),
          musicalKey: Value(fresh.musicalKey),
          loudness: Value(fresh.loudness),
          analyzedAt: Value(fresh.analyzedAt),
          modifiedAt: Value(DateTime.now()),
        ),
      );
    });
    _byHash = null;
    _bySource = null;
    await _tryDelete(AppPaths.song(old.fileName));
    await _tryDelete(AppPaths.waveFile(old.fileHash));
    await _tryDelete(AppPaths.specFile(old.fileHash));
    final c = AppPaths.cover(old.coverFile);
    if (c != null && !songs.any((o) => o.coverFile == old.coverFile)) await _tryDelete(c);
  }

  Future<void> _tryDelete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('delete failed $path: $e');
    }
  }

  // ---------- Плейлисти ----------

  Future<int> createPlaylist(String name, [List<int> trackIds = const []]) async {
    final now = DateTime.now();
    final id = await db
        .into(db.playlists)
        .insert(PlaylistsCompanion.insert(name: name.trim(), createdAt: now, updatedAt: now));
    if (trackIds.isNotEmpty) await addToPlaylist(id, trackIds);
    return id;
  }

  Future<void> renamePlaylist(int id, String name) => (db.update(db.playlists)..where((t) => t.id.equals(id)))
      .write(PlaylistsCompanion(name: Value(name.trim()), updatedAt: Value(DateTime.now())));

  Future<void> deletePlaylist(int id) => (db.delete(db.playlists)..where((t) => t.id.equals(id))).go();

  Future<bool> playlistExists(int id) async =>
      await (db.select(db.playlists)..where((t) => t.id.equals(id))).getSingleOrNull() != null;

  Future<void> addToPlaylist(int playlistId, List<int> trackIds) async {
    // З бази, а не з пам'яті: потік оновлюється із затримкою, і позиції могли б збігтися.
    final existing = await loadEntries(playlistId);
    var pos = existing.isEmpty ? 0 : existing.last.position + 1;
    await db.batch((b) {
      b.insertAll(db.playlistEntries, [
        for (final t in trackIds)
          PlaylistEntriesCompanion.insert(playlistId: playlistId, trackId: t, position: pos++),
      ]);
    });
    await _touch(playlistId);
  }

  Future<void> removeFromPlaylist(int playlistId, List<int> entryIds) async {
    await (db.delete(db.playlistEntries)..where((t) => t.id.isIn(entryIds))).go();
    await _touch(playlistId);
  }

  Future<void> reorderPlaylist(int playlistId, int oldIndex, int newIndex) async {
    final list = [...entries[playlistId] ?? const <PlaylistEntry>[]];
    if (oldIndex < 0 || oldIndex >= list.length) return;
    final e = list.removeAt(oldIndex);
    list.insert(newIndex.clamp(0, list.length), e);
    // Оптимістично оновлюємо пам'ять, щоб список не «стрибав».
    entries[playlistId] = [for (var i = 0; i < list.length; i++) list[i].copyWith(position: i)];
    notifyListeners();
    await db.batch((b) {
      for (var i = 0; i < list.length; i++) {
        b.update(
          db.playlistEntries,
          PlaylistEntriesCompanion(position: Value(i)),
          where: (t) => t.id.equals(list[i].id),
        );
      }
    });
  }

  Future<List<PlaylistEntry>> loadEntries(int playlistId) =>
      (db.select(db.playlistEntries)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  /// Задати порядок записів плейлиста. Пишемо лише ті, чия позиція змінилась.
  Future<void> setPlaylistOrder(int playlistId, List<PlaylistEntry> sorted) async {
    if (sorted.indexed.every((e) => e.$2.position == e.$1)) return;
    // Інакше синхронізація не помітить нового порядку.
    await _touch(playlistId);
    await db.batch((b) {
      for (var i = 0; i < sorted.length; i++) {
        if (sorted[i].position == i) continue;
        b.update(
          db.playlistEntries,
          PlaylistEntriesCompanion(position: Value(i)),
          where: (t) => t.id.equals(sorted[i].id),
        );
      }
    });
  }

  Future<void> _touch(int playlistId) => (db.update(
    db.playlists,
  )..where((t) => t.id.equals(playlistId))).write(PlaylistsCompanion(updatedAt: Value(DateTime.now())));

  @override
  void dispose() {
    _quietTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}

/// Розширення v2: розумні плейлисти, історія, тексти, аналіз, дублікати.
extension LibraryV2 on Library {
  // ---------- Розумні плейлисти ----------

  Future<void> seedSmartPlaylists() async {
    final count = await db.smartPlaylists.count().getSingle();
    if (count > 0) return;
    for (final (name, rules) in SmartRules.defaults) {
      await createSmartPlaylist(name, rules);
    }
  }

  Future<int> createSmartPlaylist(String name, SmartRules rules) => db
      .into(db.smartPlaylists)
      .insert(
        SmartPlaylistsCompanion.insert(
          name: name.trim(),
          rules: jsonEncode(rules.toJson()),
          createdAt: DateTime.now(),
        ),
      );

  Future<void> updateSmartPlaylist(int id, String name, SmartRules rules) =>
      (db.update(db.smartPlaylists)..where((t) => t.id.equals(id))).write(
        SmartPlaylistsCompanion(name: Value(name.trim()), rules: Value(jsonEncode(rules.toJson()))),
      );

  Future<void> deleteSmartPlaylist(int id) =>
      (db.delete(db.smartPlaylists)..where((t) => t.id.equals(id))).go();

  /// Список треків змінився — отже й `songs` вже інший об'єкт; доти віддаємо готове.
  List<Song> smartSongs(SmartPlaylistRow row) {
    final have = _smartCache[row.id];
    if (have != null && have.$1 == row.rules && identical(have.$2, songs)) return have.$3;
    final r = SmartRules.parse(row.rules).apply(songs, seed: row.id);
    _smartCache[row.id] = (row.rules, songs, r);
    return r;
  }

  // ---------- Історія ----------

  /// Створює запис історії (повертає id) або оновлює тривалість наявного.
  Future<int?> saveHistory(int? rowId, int trackId, DateTime at, int listenedMs) async {
    if (!byId.containsKey(trackId)) return rowId;
    if (rowId != null) {
      await (db.update(
        db.playHistory,
      )..where((t) => t.id.equals(rowId))).write(PlayHistoryCompanion(listenedMs: Value(listenedMs)));
      return rowId;
    }
    return db
        .into(db.playHistory)
        .insert(PlayHistoryCompanion.insert(trackId: trackId, playedAt: at, listenedMs: listenedMs));
  }

  /// Скільки часу слухали ці треки.
  Future<int> listenedMs(Set<int> ids) async {
    if (ids.isEmpty) return 0;
    final sum = db.playHistory.listenedMs.sum();
    final q = db.selectOnly(db.playHistory)
      ..addColumns([db.playHistory.trackId, sum])
      ..groupBy([db.playHistory.trackId]);
    var total = 0;
    for (final r in await q.get()) {
      if (ids.contains(r.read(db.playHistory.trackId))) total += r.read(sum) ?? 0;
    }
    return total;
  }

  Future<List<PlayRecord>> historySince(DateTime since) =>
      (db.select(db.playHistory)..where((t) => t.playedAt.isBiggerOrEqualValue(since))).get();

  // ---------- Тексти й аналіз ----------

  Future<void> setLyrics(int id, String lyrics, {bool auto = false}) => patchSong(
    id,
    TracksCompanion(lyrics: Value(lyrics), modifiedAt: auto ? const Value.absent() : Value(DateTime.now())),
  );

  /// Позначити всі треки як непроаналізовані (після оновлення алгоритму).
  Future<void> resetAnalysis() => db.update(db.tracks).write(const TracksCompanion(analyzedAt: Value(null)));

  Future<void> setAnalysis(int id, {double? bpm, String? key, double? loudness, int? durationMs}) =>
      patchSong(
        id,
        TracksCompanion(
          bpm: Value(bpm),
          musicalKey: Value(key),
          loudness: Value(loudness),
          analyzedAt: Value(DateTime.now()),
          // Тривалість з декодованого звуку точніша за теги (бувають биті, як «9:59:59»).
          durationMs: durationMs == null ? const Value.absent() : Value(durationMs),
        ),
        quiet: true,
      );

  // ---------- Дублікати ----------

  /// Групи схожих треків: однакові назва+виконавець (без регістру/дужок) і тривалість ±3 с.
  List<List<Song>> findDuplicates() {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    final groups = <String, List<Song>>{};
    for (final s in songs) {
      (groups['${norm(s.title)}|${norm(s.artist)}'] ??= []).add(s);
    }
    final out = <List<Song>>[];
    for (final g in groups.values) {
      if (g.length < 2) continue;
      g.sort((a, b) => a.durationMs.compareTo(b.durationMs));
      var cluster = <Song>[g.first];
      for (final s in g.skip(1)) {
        if (s.durationMs == 0 ||
            cluster.last.durationMs == 0 ||
            (s.durationMs - cluster.last.durationMs).abs() <= 3000) {
          cluster.add(s);
        } else {
          if (cluster.length > 1) out.add(cluster);
          cluster = [s];
        }
      }
      if (cluster.length > 1) out.add(cluster);
    }
    return out;
  }
}

extension LibraryMerge on Library {
  /// Залишає [keepId], а [removeIds] видаляє, перенісши їх у плейлисти,
  /// історію, лічильник прослуховувань і «улюблене».
  Future<void> mergeDuplicates(int keepId, List<int> removeIds) async {
    final keep = byId[keepId];
    if (keep == null || removeIds.isEmpty) return;
    final removed = removeIds.map((i) => byId[i]).whereType<Song>().toList();
    // Обкладинку видаленого дубліката копіюємо під новим ім'ям — оригінал буде видалено.
    String? adopted;
    final donor = removed.map((r) => r.coverFile).whereType<String>().firstOrNull;
    if (keep.coverFile == null && donor != null) {
      adopted = '${keep.fileHash}_merged${donor.substring(donor.lastIndexOf('.'))}';
      try {
        await File(AppPaths.cover(donor)!).copy(AppPaths.cover(adopted)!);
      } catch (_) {
        adopted = null;
      }
    }
    await db.transaction(() async {
      await (db.update(
        db.playlistEntries,
      )..where((t) => t.trackId.isIn(removeIds))).write(PlaylistEntriesCompanion(trackId: Value(keepId)));
      // У плейлисті могли бути обидва — лишаємо один запис.
      await db.customUpdate(
        'DELETE FROM playlist_entries WHERE track_id = ?1 AND id NOT IN '
        '(SELECT MIN(id) FROM playlist_entries WHERE track_id = ?1 GROUP BY playlist_id)',
        variables: [Variable<int>(keepId)],
        updates: {db.playlistEntries},
        updateKind: UpdateKind.delete,
      );
      await (db.update(
        db.playHistory,
      )..where((t) => t.trackId.isIn(removeIds))).write(PlayHistoryCompanion(trackId: Value(keepId)));
      DateTime? last = keep.lastPlayedAt;
      for (final r in removed) {
        if (r.lastPlayedAt != null && (last == null || r.lastPlayedAt!.isAfter(last))) last = r.lastPlayedAt;
      }
      await (db.update(db.tracks)..where((t) => t.id.equals(keepId))).write(
        TracksCompanion(
          playCount: Value(keep.playCount + removed.fold<int>(0, (a, r) => a + r.playCount)),
          liked: Value(keep.liked || removed.any((r) => r.liked)),
          lastPlayedAt: Value(last),
          coverFile: Value(keep.coverFile ?? adopted),
        ),
      );
    });
    await deleteSongs(removeIds);
  }
}
