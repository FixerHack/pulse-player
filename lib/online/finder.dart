import '../core/platform.dart';
import '../core/proc.dart';
import 'match.dart';
import 'ytmusic.dart';

/// Пошук треків в інтернеті за назвою.
class OnlineFinder {
  OnlineFinder._();

  /// SoundCloud шукаємо через yt-dlp (у нього вбудована підтримка).
  static Future<List<OnlineTrack>> soundcloud(String query, {int limit = 20}) async {
    final r = await Tools.runYtDlp([
      '-J',
      '--flat-playlist',
      '--no-warnings',
      'scsearch$limit:$query',
    ], timeout: const Duration(seconds: 40));
    if (r.exitCode != 0) throw Exception((r.stderr as String).trim().split('\n').last);
    final j = await decodeJsonBg(r.stdout as String);
    return [
      for (final e in ((j as Map)['entries'] as List? ?? const []).whereType<Map<String, dynamic>>())
        ?soundcloudTrack(e),
    ];
  }

  static OnlineTrack? soundcloudTrack(Map<String, dynamic> e) {
    final url = (e['webpage_url'] ?? e['url']) as String?;
    if (url == null) return null;
    // На SoundCloud назва часто «Виконавець - Назва».
    final (fromTitle, title) = splitVideoTitle('${e['title'] ?? ''}');
    final artists = (e['artists'] as List?)?.map((a) => '$a').join(', ');
    String? thumb;
    for (final t in (e['thumbnails'] as List? ?? const []).whereType<Map>()) {
      if (t['id'] == 't500x500') thumb = t['url'] as String?;
    }
    return OnlineTrack(
      source: 'SoundCloud',
      url: url,
      title: title,
      artist: fromTitle ?? (artists != null && artists.isNotEmpty ? artists : '${e['uploader'] ?? ''}'),
      durationSec: (e['duration'] as num?)?.round(),
      thumb: thumb,
    );
  }

  /// Звичайний пошук YouTube (не лише музика) — запасний варіант.
  static Future<List<OnlineTrack>> youtube(String query, {int limit = 8}) async {
    final r = await Tools.runYtDlp([
      '-J',
      '--flat-playlist',
      '--no-warnings',
      'ytsearch$limit:$query',
    ], timeout: const Duration(seconds: 40));
    if (r.exitCode != 0) throw Exception((r.stderr as String).trim().split('\n').last);
    final j = await decodeJsonBg(r.stdout as String);
    return [
      for (final e in ((j as Map)['entries'] as List? ?? const []).whereType<Map<String, dynamic>>())
        if (e['url'] is String && e['ie_key'] == 'Youtube')
          () {
            final channel = '${e['channel'] ?? e['uploader'] ?? ''}'.replaceAll(RegExp(r'\s*-\s*Topic$'), '');
            final (artist, title) = splitVideoTitle('${e['title'] ?? ''}');
            return OnlineTrack(
              source: 'YouTube',
              url: e['url'] as String,
              id: e['id'] as String?,
              title: title,
              artist: artist ?? channel,
              uploader: channel,
              durationSec: (e['duration'] as num?)?.round(),
              thumb: e['id'] == null ? null : 'https://i.ytimg.com/vi/${e['id']}/mqdefault.jpg',
            );
          }(),
    ];
  }

  static OnlineTrack? best(WantedTrack w, Iterable<OnlineTrack> found, {String? excludeId}) {
    OnlineTrack? best;
    var top = minMatchScore;
    for (final t in found) {
      if (excludeId != null && t.id == excludeId) continue;
      final s = matchScore(
        w,
        title: t.title,
        artist: t.artist,
        album: t.album,
        uploader: t.uploader,
        durationSec: t.durationSec,
      );
      if (s > top) {
        top = s;
        best = t;
      }
    }
    return best;
  }

  /// Той самий трек на YouTube Music, а якщо немає — на YouTube.
  static Future<OnlineTrack?> match(WantedTrack w, {String? excludeId}) async {
    final q = '${firstArtist(w.artist)} ${w.title}'.trim();
    try {
      final m = best(w, await YtMusic.search(q), excludeId: excludeId);
      if (m != null) return m;
      if (w.album.isNotEmpty) {
        final m = best(w, await YtMusic.search('$q ${w.album}'), excludeId: excludeId);
        if (m != null) return m;
      }
    } catch (_) {
      // Далі спробуємо звичайний YouTube.
    }
    // Помилка тут (немає мережі) — це не «трек не знайдено»: завантажувач спробує ще раз.
    return best(w, await youtube(q), excludeId: excludeId);
  }
}
