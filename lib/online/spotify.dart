import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'match.dart';

/// Вміст посилання Spotify: трек, альбом або плейлист.
class SpotifyItem {
  SpotifyItem({required this.type, required this.title, required this.tracks, this.truncated = false});

  /// track | album | playlist
  final String type;
  final String title;
  final List<WantedTrack> tracks;

  /// Spotify віддав лише початок довгого плейлиста.
  final bool truncated;
}

/// Читає публічні дані Spotify (назви, виконавці, тривалість) зі сторінки вбудованого плеєра.
///
/// Сам звук Spotify захищений DRM, тож музика звідти не береться: за цими даними Pulse
/// шукає той самий трек на YouTube Music.
class Spotify {
  Spotify._();

  static const _headers = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36',
  };

  /// Стільки треків показує сторінка вбудованого плеєра.
  static const maxTracks = 100;

  static bool isSpotifyUrl(String s) {
    final t = s.trim();
    if (t.startsWith('spotify:')) return parse(t) != null;
    final host = Uri.tryParse(t)?.host ?? '';
    return host == 'open.spotify.com' || host == 'spotify.link' || host == 'spotify.app.link';
  }

  /// (тип, id) з посилання open.spotify.com/[intl-xx/]track/… або spotify:track:….
  static (String, String)? parse(String s) {
    final m = RegExp(
      r'(?:open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?|spotify:)(track|album|playlist)[/:]([A-Za-z0-9]{10,})',
    ).firstMatch(s);
    return m == null ? null : (m.group(1)!, m.group(2)!);
  }

  static Future<SpotifyItem> fetch(String url) async {
    var ref = parse(url);
    if (ref == null && Uri.tryParse(url)?.host != 'open.spotify.com') {
      ref = parse(await _expand(url)); // коротке посилання spotify.link
    }
    if (ref == null) {
      throw const FormatException('Підтримуються посилання Spotify на трек, альбом або плейлист');
    }
    final res = await http
        .get(Uri.parse('https://open.spotify.com/embed/${ref.$1}/${ref.$2}'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 404) throw const FormatException('Spotify не знайшов цього посилання');
    if (res.statusCode != 200) throw HttpException('Spotify: HTTP ${res.statusCode}');
    return parseEmbed(utf8.decode(res.bodyBytes));
  }

  /// Коротке посилання веде на сторінку, де є адреса open.spotify.com.
  static Future<String> _expand(String url) async {
    final res = await http.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 15));
    final m = RegExp(r'open\.spotify\.com/(?:intl-[\w-]+/)?(?:track|album|playlist)/[A-Za-z0-9]+')
        .firstMatch(res.body);
    return m == null ? '' : 'https://${m.group(0)}';
  }

  /// Розбір сторінки (окремо — для тестів).
  static SpotifyItem parseEmbed(String html) {
    final m = RegExp(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', dotAll: true).firstMatch(html);
    final data = m == null ? null : jsonDecode(m.group(1)!) as Map<String, dynamic>;
    final e = data?['props']?['pageProps']?['state']?['data']?['entity'] as Map<String, dynamic>?;
    if (e == null) {
      throw const FormatException('Spotify не віддав дані (плейлист приватний або посилання застаріло)');
    }
    final type = '${e['type']}';
    final name = '${e['title'] ?? e['name'] ?? ''}'.trim();
    final cover = _cover(e);
    if (type == 'track') {
      final date = e['releaseDate']?['isoString'] as String?;
      return SpotifyItem(
        type: type,
        title: name,
        tracks: [
          WantedTrack(
            title: name,
            artist: [for (final a in (e['artists'] as List? ?? const [])) '${a['name']}'].join(', '),
            durationSec: _sec(e['duration']),
            coverUrl: cover,
            year: date == null ? null : DateTime.tryParse(date)?.year,
          ),
        ],
      );
    }
    final list = (e['trackList'] as List? ?? const []).whereType<Map<String, dynamic>>().toList();
    return SpotifyItem(
      type: type,
      title: name,
      truncated: type == 'playlist' && list.length >= maxTracks,
      tracks: [
        for (final t in list)
          if ('${t['title'] ?? ''}'.trim().isNotEmpty && t['entityType'] != 'episode')
            WantedTrack(
              title: '${t['title']}'.trim(),
              // Між виконавцями Spotify ставить нерозривний пробіл.
              artist: '${t['subtitle'] ?? ''}'.replaceAll('\u00a0', ' ').trim(),
              album: type == 'album' ? name : '',
              durationSec: _sec(t['duration']),
              coverUrl: type == 'album' ? cover : null,
            ),
      ],
    );
  }

  static int? _sec(Object? ms) => ms is num && ms > 0 ? (ms / 1000).round() : null;

  static String? _cover(Map<String, dynamic> e) {
    final imgs = (e['visualIdentity']?['image'] as List?)?.whereType<Map>().toList() ?? [];
    if (imgs.isEmpty) return ((e['coverArt']?['sources'] as List?)?.firstOrNull as Map?)?['url'] as String?;
    imgs.sort((a, b) => ((b['maxWidth'] as num?) ?? 0).compareTo((a['maxWidth'] as num?) ?? 0));
    return imgs.first['url'] as String?;
  }
}
