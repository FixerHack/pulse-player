import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/paths.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import 'match.dart';
import 'ytmusic.dart';

/// Рядок синхронізованого тексту.
class LyricLine {
  LyricLine(this.time, this.text);
  final Duration time;
  final String text;
}

class Lyrics {
  Lyrics({required this.synced, required this.lines, required this.plain});
  final bool synced;
  final List<LyricLine> lines;
  final String plain;

  static final _tag = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');

  static Lyrics parse(String raw) {
    final lines = <LyricLine>[];
    for (final line in const LineSplitter().convert(raw)) {
      final matches = _tag.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.substring(matches.last.end).trim();
      for (final m in matches) {
        final frac = m.group(3) ?? '0';
        final ms = int.parse(frac.padRight(3, '0').substring(0, 3));
        lines.add(
          LyricLine(
            Duration(minutes: int.parse(m.group(1)!), seconds: int.parse(m.group(2)!), milliseconds: ms),
            text,
          ),
        );
      }
    }
    lines.sort((a, b) => a.time.compareTo(b.time));
    if (lines.length >= 3) {
      return Lyrics(synced: true, lines: lines, plain: lines.map((l) => l.text).join('\n'));
    }
    final plain = raw.replaceAll(_tag, '').trim();
    return Lyrics(synced: false, lines: const [], plain: plain);
  }
}

/// Тексти (LRCLIB) та обкладинки (iTunes Search). Обидва сервіси безкоштовні, без ключів.
class OnlineService extends ChangeNotifier {
  OnlineService(this.library, this.settings);
  final Library library;
  final Settings settings;

  static const _ua = {'User-Agent': 'Pulse music player 0.2 (https://github.com/)'};
  final Set<int> _lyricsInFlight = {};

  /// Для розширень (CoverUpgrade): notifyListeners захищений.
  void notifyChanged() => notifyListeners();

  /// Останній прохід покращення обкладинок справді дістався до сервісу (а не впав без мережі).
  bool coversReached = false;
  bool coversBusy = false;
  int coversDone = 0;
  int coversTotal = 0;

  /// Повертає текст пісні: з бібліотеки, а якщо його ще не шукали — з LRCLIB.
  Future<Lyrics?> lyricsFor(Song s, {bool force = false}) async {
    if (!force && s.lyrics != null) {
      return s.lyrics!.trim().isEmpty ? null : Lyrics.parse(s.lyrics!);
    }
    if (!settings.fetchLyrics && !force) return null;
    if (_lyricsInFlight.contains(s.id)) return null;
    _lyricsInFlight.add(s.id);
    try {
      final raw = await _fetchLyrics(s);
      await library.setLyrics(s.id, raw ?? '', auto: !force);
      return raw == null ? null : Lyrics.parse(raw);
    } catch (e) {
      debugPrint('lyrics fetch failed: $e');
      return null;
    } finally {
      _lyricsInFlight.remove(s.id);
    }
  }

  Future<String?> _fetchLyrics(Song s) async {
    if (s.title.trim().isEmpty) return null;
    final params = {
      'track_name': s.title,
      'artist_name': s.artist,
      if (s.album.isNotEmpty) 'album_name': s.album,
      if (s.durationMs > 0) 'duration': '${(s.durationMs / 1000).round()}',
    };
    var res = await http
        .get(Uri.https('lrclib.net', '/api/get', params), headers: _ua)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode == 200) {
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return _pick(j);
    }
    // Запасний варіант — пошук без точного збігу альбому/тривалості.
    res = await http
        .get(Uri.https('lrclib.net', '/api/search', {'q': '${s.artist} ${s.title}'.trim()}), headers: _ua)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode == 404) return null;
    // Тимчасовий збій сервісу — не запам'ятовуємо як «тексту немає».
    if (res.statusCode != 200) throw HttpException('LRCLIB: HTTP ${res.statusCode}');
    final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
    for (final item in list.whereType<Map<String, dynamic>>()) {
      final d = (item['duration'] as num?)?.toDouble();
      if (s.durationMs > 0 && d != null && (d - s.durationMs / 1000).abs() > 6) continue;
      final r = _pick(item);
      if (r != null) return r;
    }
    return null;
  }

  static String? _pick(Map<String, dynamic> j) {
    final synced = (j['syncedLyrics'] as String?)?.trim();
    if (synced != null && synced.isNotEmpty) return synced;
    final plain = (j['plainLyrics'] as String?)?.trim();
    if (plain != null && plain.isNotEmpty) return plain;
    return null;
  }

  /// Шукає обкладинку для треку (і всіх треків того ж альбому без обкладинки).
  Future<bool> findCover(Song s) async {
    final hasAlbum = s.album.isNotEmpty;
    final term = hasAlbum ? '${s.artist} ${s.album}' : '${s.artist} ${s.title}';
    if (term.trim().isEmpty) return false;
    try {
      final res = await http
          .get(
            Uri.https('itunes.apple.com', '/search', {
              'term': term.trim(),
              'entity': hasAlbum ? 'album' : 'song',
              'limit': '5',
            }),
            headers: _ua,
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return false;
      final results = ((jsonDecode(utf8.decode(res.bodyBytes)) as Map)['results'] as List?) ?? const [];
      String? url;
      for (final r in results.whereType<Map>()) {
        final art = r['artworkUrl100'] as String?;
        if (art == null) continue;
        final artist = (r['artistName'] as String? ?? '').toLowerCase();
        if (s.artist.isNotEmpty && !artist.contains(s.artist.toLowerCase().split(' ').first)) continue;
        url = art.replaceAll('100x100bb', '1000x1000bb');
        break;
      }
      if (url == null) return false;
      final img = await http.get(Uri.parse(url), headers: _ua).timeout(const Duration(seconds: 20));
      if (img.statusCode != 200 || img.bodyBytes.length < 1000) return false;
      final name = '${s.fileHash}_web.jpg';
      await File(AppPaths.cover(name)!).writeAsBytes(img.bodyBytes);
      final targets = hasAlbum
          ? library.songs.where(
              (o) =>
                  o.album.toLowerCase() == s.album.toLowerCase() &&
                  albumArtistOf(o).toLowerCase() == albumArtistOf(s).toLowerCase() &&
                  (o.coverFile == null || o.id == s.id),
            )
          : [s];
      for (final t in targets.toList()) {
        await library.setCover(t.id, name);
      }
      return true;
    } catch (e) {
      debugPrint('cover fetch failed: $e');
      return false;
    }
  }

  /// Масовий пошук обкладинок для всіх треків без них.
  Future<int> findMissingCovers() async {
    if (coversBusy) return 0;
    final todo = <Song>[];
    final seenAlbums = <String>{};
    for (final s in library.songs.where((s) => s.coverFile == null && s.artist.isNotEmpty)) {
      final k = s.album.isEmpty ? 'id${s.id}' : Album.albumKey(s.album, albumArtistOf(s));
      if (seenAlbums.add(k)) todo.add(s);
    }
    coversBusy = true;
    coversDone = 0;
    coversTotal = todo.length;
    notifyListeners();
    var found = 0;
    for (final s in todo) {
      if (await findCover(s)) found++;
      coversDone++;
      notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    coversBusy = false;
    notifyListeners();
    return found;
  }
}

extension CoverUpgrade on OnlineService {
  /// Замінює дрібні мініатюри YouTube на квадратні обкладинки 1200×1200 з YouTube Music.
  Future<int> upgradeYoutubeCovers() async {
    if (coversBusy) return 0;
    final todo = library.songs.where((s) {
      final src = s.source;
      if (src == null || youtubeId(src) == null) return false;
      // Уже покращені пропускаємо.
      return !(s.coverFile?.endsWith('_hq.jpg') ?? false);
    }).toList();
    debugPrint('cover upgrade: ${todo.length} tracks to check');
    coversReached = todo.isEmpty;
    if (todo.isEmpty) return 0;
    coversBusy = true;
    coversDone = 0;
    coversTotal = todo.length;
    notifyChanged();
    var upgraded = 0;
    // Треки одного альбому мають однакову обкладинку — не завантажуємо її двічі.
    final byUrl = <String, String>{};
    for (final s in todo) {
      try {
        final vid = youtubeId(s.source!)!;
        final url = await YtMusic.coverUrl(
          vid,
          wanted: WantedTrack(title: s.title, artist: s.artist, album: s.album),
        );
        if (url == null) debugPrint('cover upgrade: no cover for $vid');
        if (url != null) {
          coversReached = true;
          var name = byUrl[url];
          if (name == null) {
            final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
            if (res.statusCode == 200 && res.bodyBytes.length > 2000) {
              name = '${s.fileHash}_hq.jpg';
              await File(AppPaths.cover(name)!).writeAsBytes(res.bodyBytes);
              byUrl[url] = name;
            }
          }
          if (name != null) {
            await library.setCover(s.id, name, auto: true);
            upgraded++;
          }
        }
      } catch (e) {
        debugPrint('cover upgrade failed for ${s.title}: $e');
      }
      coversDone++;
      notifyChanged();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    coversBusy = false;
    notifyChanged();
    return upgraded;
  }
}
