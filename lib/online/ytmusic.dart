import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/paths.dart';

/// Результат онлайн-пошуку.
class OnlineTrack {
  OnlineTrack({
    required this.source,
    required this.url,
    required this.title,
    this.id,
    this.artist = '',
    this.album = '',
    this.durationSec,
    this.thumb,
  });
  final String source; // 'YouTube Music' | 'SoundCloud'
  final String url;
  final String? id;
  final String title;
  final String artist;
  final String album;
  final int? durationSec;
  final String? thumb;
}

/// Мінімальний клієнт веб-API YouTube Music (той, яким користується music.youtube.com).
/// Дає пошук з виконавцем/альбомом/тривалістю і квадратні обкладинки у високій якості.
class YtMusic {
  YtMusic._();

  static const _base = 'https://music.youtube.com/youtubei/v1';
  static const _headers = {
    'Content-Type': 'application/json',
    'Origin': 'https://music.youtube.com',
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36',
  };
  static const _context = {
    'client': {'clientName': 'WEB_REMIX', 'clientVersion': '1.20251015.01.00', 'hl': 'uk', 'gl': 'UA'},
  };

  /// Фільтр «лише пісні».
  static const _songsFilter = 'EgWKAQIIAWoMEA4QChADEAQQCRAF';

  static Future<Map<String, dynamic>> _post(String endpoint, Map<String, dynamic> body) async {
    final res = await http
        .post(
          Uri.parse('$_base/$endpoint?prettyPrint=false'),
          headers: _headers,
          body: jsonEncode({'context': _context, ...body}),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw HttpException('YouTube Music: HTTP ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  /// Обкладинки googleusercontent можна запросити в будь-якому розмірі.
  static String hiRes(String url, [int size = 1200]) =>
      url.replaceAllMapped(RegExp(r'=w\d+-h\d+'), (_) => '=w$size-h$size');

  static Future<List<OnlineTrack>> search(String query) async {
    final j = await _post('search', {'query': query, 'params': _songsFilter});
    final items = <Map<String, dynamic>>[];
    void walk(Object? o) {
      if (o is Map) {
        final r = o['musicResponsiveListItemRenderer'];
        if (r is Map<String, dynamic>) items.add(r);
        for (final v in o.values) {
          walk(v);
        }
      } else if (o is List) {
        for (final v in o) {
          walk(v);
        }
      }
    }

    walk(j);
    final out = <OnlineTrack>[];
    for (final it in items) {
      final id = (it['playlistItemData'] as Map?)?['videoId'] as String?;
      if (id == null) continue;
      final cols = (it['flexColumns'] as List?) ?? const [];
      List<Map> runs(int i) => i < cols.length
          ? (((cols[i] as Map)['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs'] as List?) ??
                    const [])
                .cast<Map>()
          : const [];
      final title = runs(0).map((r) => r['text']).join();
      final artists = <String>[];
      var album = '';
      int? duration;
      for (final r in runs(1)) {
        final text = '${r['text']}';
        final type =
            r['navigationEndpoint']?['browseEndpoint']?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType'];
        if (type == 'MUSIC_PAGE_TYPE_ARTIST') {
          artists.add(text);
        } else if (type == 'MUSIC_PAGE_TYPE_ALBUM') {
          album = text;
        } else {
          final m = RegExp(r'^(?:(\d+):)?(\d+):(\d\d)$').firstMatch(text.trim());
          if (m != null) {
            duration =
                int.parse(m.group(1) ?? '0') * 3600 + int.parse(m.group(2)!) * 60 + int.parse(m.group(3)!);
          }
        }
      }
      final thumbs =
          (it['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List?) ?? const [];
      final thumb = thumbs.isEmpty ? null : (thumbs.last as Map)['url'] as String?;
      out.add(
        OnlineTrack(
          source: 'YouTube Music',
          url: 'https://music.youtube.com/watch?v=$id',
          id: id,
          title: title,
          artist: artists.join(', '),
          album: album,
          durationSec: duration,
          thumb: thumb == null ? null : hiRes(thumb, 544),
        ),
      );
    }
    return out;
  }

  /// Квадратна обкладинка альбому для відео YouTube у високій якості.
  /// Для «аудіотреків» вона є одразу; для кліпів шукаємо ту саму пісню серед пісень YouTube Music.
  static Future<String?> coverUrl(String videoId) async {
    try {
      final p = await _post('player', {'videoId': videoId});
      final details = p['videoDetails'] as Map<String, dynamic>?;
      final thumbs = (details?['thumbnail']?['thumbnails'] as List?) ?? const [];
      final best = thumbs.isEmpty ? null : (thumbs.last as Map)['url'] as String?;
      if (best != null && best.contains('googleusercontent.com')) return hiRes(best);
      final title = details?['title'] as String?;
      final author = details?['author'] as String?;
      if (title == null) return null;
      final found = await search('${author ?? ''} $title'.trim());
      final want = _words(title);
      for (final t in found.take(5)) {
        final got = _words(t.title);
        if (t.thumb != null && want.where(got.contains).length >= (want.length * 0.6).ceil()) {
          return hiRes(t.thumb!);
        }
      }
    } catch (e) {
      debugPrint('ytmusic cover failed: $e');
    }
    return null;
  }

  /// Завантажує обкладинку у файл (у тимчасову папку), повертає шлях.
  static Future<String?> downloadCover(String videoId) async {
    final url = await coverUrl(videoId);
    if (url == null) return null;
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || res.bodyBytes.length < 2000) return null;
      final path = '${AppPaths.temp.path}${Platform.pathSeparator}cover_$videoId.jpg';
      await File(path).writeAsBytes(res.bodyBytes);
      return path;
    } catch (_) {
      return null;
    }
  }

  static Set<String> _words(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.length > 1)
      .toSet();
}
