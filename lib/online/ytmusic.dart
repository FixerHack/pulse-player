import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'match.dart';

/// Результат онлайн-пошуку.
class OnlineTrack {
  OnlineTrack({
    required this.source,
    required this.url,
    required this.title,
    this.id,
    this.artist = '',
    this.album = '',
    this.uploader = '',
    this.durationSec,
    this.thumb,
  });

  /// YouTube Music | YouTube | SoundCloud
  final String source;
  final String url;
  final String? id;
  final String title;
  final String artist;
  final String album;

  /// Канал, якщо виконавця взято з назви відео.
  final String uploader;
  final int? durationSec;
  final String? thumb;
}

/// Відео, яке можна показати до треку.
class VideoCandidate {
  const VideoCandidate({
    required this.id,
    required this.title,
    required this.channel,
    required this.durationSec,
    this.official = false,
    this.inSync = false,
  });
  final String id;
  final String title;
  final String channel;
  final int durationSec;

  /// Офіційний кліп виконавця.
  final bool official;

  /// Тривалість як у треку: рухи губ збігатимуться зі звуком.
  final bool inSync;
}

/// Реліз або схожий виконавець у профілі.
class ArtistCard {
  const ArtistCard({required this.title, required this.subtitle, required this.id, this.thumb});
  final String title;
  final String subtitle;

  /// Для релізу — id плейлиста з його треками, для виконавця — id профілю.
  final String id;
  final String? thumb;
}

/// Профіль виконавця з YouTube Music.
class ArtistInfo {
  const ArtistInfo({
    required this.name,
    required this.songs,
    this.description = '',
    this.listeners = '',
    this.photo,
    this.albums = const [],
    this.related = const [],
    this.songsId,
    this.moreReleases = const [],
  });
  final String name;
  final String description;

  /// «2,3 млн слухачів на місяць»
  final String listeners;
  final String? photo;
  final List<OnlineTrack> songs;
  final List<ArtistCard> albums;
  final List<ArtistCard> related;

  /// Де лежить повний список пісень (null — у [songs] уже все).
  final String? songsId;

  /// Сторінки «усі альбоми» й «усі сингли»: (id, params).
  final List<(String, String?)> moreReleases;

  /// Показано лише початок — решту дає [YtMusic.artistFull].
  bool get partial => songsId != null || moreReleases.isNotEmpty;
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

  /// Фільтр «лише відео».
  static const _videosFilter = 'EgWKAQIQAWoMEA4QChADEAQQCRAF';

  /// Фільтр «лише виконавці».
  static const _artistsFilter = 'EgWKAQIgAWoMEA4QChADEAQQCRAF';

  static Future<Map<String, dynamic>> _post(String endpoint, Map<String, dynamic> body) async {
    try {
      return await _send(endpoint, body, const Duration(seconds: 8));
    } on TimeoutException {
      // З'єднання часом «зависає» без відповіді, а нове відповідає одразу.
      return _send(endpoint, body, const Duration(seconds: 15));
    }
  }

  static Future<Map<String, dynamic>> _send(
    String endpoint,
    Map<String, dynamic> body,
    Duration timeout,
  ) async {
    final res = await http
        .post(
          Uri.parse('$_base/$endpoint?prettyPrint=false'),
          headers: _headers,
          body: jsonEncode({'context': _context, ...body}),
        )
        .timeout(timeout);
    if (res.statusCode != 200) throw HttpException('YouTube Music: HTTP ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  /// Обкладинки googleusercontent можна запросити в будь-якому розмірі.
  static String hiRes(String url, [int size = 1200]) =>
      url.replaceAllMapped(RegExp(r'=w\d+-h\d+'), (_) => '=w$size-h$size');

  /// Усі вкладені об'єкти з ключем [key], де б вони не лежали у відповіді.
  static List<Map<String, dynamic>> _all(Object? root, String key) {
    final items = <Map<String, dynamic>>[];
    void walk(Object? o) {
      if (o is Map) {
        final r = o[key];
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

    walk(root);
    return items;
  }

  static String _text(Object? t) =>
      t is Map ? ((t['runs'] as List?) ?? const []).map((r) => '${(r as Map)['text']}').join() : '';

  static String? _thumb(Object? o) {
    for (final t in _all(o, 'musicThumbnailRenderer')) {
      final list = t['thumbnail']?['thumbnails'] as List?;
      if (list != null && list.isNotEmpty) return (list.last as Map)['url'] as String?;
    }
    return null;
  }

  static Future<List<OnlineTrack>> search(String query) async =>
      parseTracks(await _post('search', {'query': query, 'params': _songsFilter}));

  /// Повна назва відео на самому YouTube; null — її не видають (вбудовування заборонено).
  static Future<String?> _videoTitle(String videoId) async {
    final res = await http
        .get(
          Uri.https('www.youtube.com', '/oembed', {
            'format': 'json',
            'url': 'https://www.youtube.com/watch?v=$videoId',
          }),
          headers: {'User-Agent': _headers['User-Agent']!},
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 500 || res.statusCode == 429) {
      throw HttpException('YouTube: HTTP ${res.statusCode}');
    }
    if (res.statusCode != 200) return null;
    return (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['title'] as String?;
  }

  /// Студійний запис пісні з кліпу [videoId]. Концерти, ремікси й інші особливі версії не замінюються. isAudio — це вже й є аудіотрек; clip — що це за відео
  /// (null, якщо воно недоступне).
  /// У кліпах бувають вступи, діалоги й звуки зі сцени, яких у самій пісні немає.
  static Future<({bool isAudio, OnlineTrack? track, WantedTrack? clip})> audioFor(String videoId) async {
    final v = _all(
      await _post('next', {'videoId': videoId}),
      'playlistPanelVideoRenderer',
    ).where((r) => r['videoId'] == videoId).firstOrNull;
    if (v == null) return (isAudio: false, track: null, clip: null);
    final type = _all(v, 'watchEndpointMusicConfig').firstOrNull?['musicVideoType'];
    if (type == 'MUSIC_VIDEO_TYPE_ATV' || type == 'MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC') {
      return (isAudio: true, track: null, clip: null);
    }
    final sec = _text(v['lengthText'])
        .split(':')
        .map(int.tryParse)
        .fold<int?>(0, (a, b) => a == null || b == null ? null : a * 60 + b);
    final channel = _text(v['longBylineText']).split(' • ').first.trim();
    // YouTube Music скорочує назви: «Гой еси (LIVE @ Москва, Музеон)» там просто «Гой еси».
    final real = await _videoTitle(videoId);
    final special = real != null && isSpecialVersion(real);
    final (artist, title) = splitVideoTitle(special ? real : _text(v['title']));
    final clip = WantedTrack(title: title, artist: artist ?? channel, durationSec: sec);
    if (special || isSpecialVersion(title) || sec == null || sec == 0) {
      return (isAudio: false, track: null, clip: clip);
    }
    for (final (a, t) in {
      if (artist != null) (artist, title),
      // Тире могло бути частиною назви, а виконавець — сам канал.
      (channel, artist == null ? title : '$artist - $title'),
    }) {
      if (a.isEmpty) continue;
      final w = WantedTrack(title: t, artist: a, durationSec: sec);
      final found = pickAudio(
        w,
        await search('${firstArtist(a)} $t'),
        official: type == 'MUSIC_VIDEO_TYPE_OMV',
      );
      if (found != null) return (isAudio: false, track: found, clip: clip);
    }
    return (isAudio: false, track: null, clip: clip);
  }

  /// Офіційний кліп буває значно довшим за пісню. Для аматорських відео тривалість має збігатися:
  /// інакше це радше концерт або переробка, тобто інший запис.
  /// [anyLength] — тривалість кліпу нічого не каже про пісню (замість неї був ремікс).
  static OnlineTrack? pickAudio(
    WantedTrack clip,
    List<OnlineTrack> songs, {
    required bool official,
    bool anyLength = false,
  }) {
    final w = official || anyLength
        ? WantedTrack(title: clip.title, artist: clip.artist, album: clip.album)
        : clip;
    OnlineTrack? best;
    var top = minMatchScore;
    for (final t in songs) {
      final sec = t.durationSec;
      if (sec == null || (clip.durationSec == null && !anyLength)) continue;
      final longer = anyLength ? 0 : clip.durationSec! - sec;
      if (longer < -15 || longer > (official ? 240 : 15)) continue;
      final s =
          matchScore(w, title: t.title, artist: t.artist, album: t.album, durationSec: sec) -
          longer.abs() / 1000;
      if (s > top) {
        top = s;
        best = t;
      }
    }
    return best;
  }

  /// Відео до треку, найкращі спершу: офіційні кліпи, потім аматорські з тією самою піснею.
  /// Ремікси, кавери й чужі пісні відкинуто. Чи не статична це картинка — перевіряє викликач.
  static Future<List<VideoCandidate>> videosFor(WantedTrack w) async {
    final artist = firstArtist(w.artist);
    // Видача непостійна: головного кліпу в ній інколи бракує, тож питаємо двічі.
    final pages = await Future.wait([
      for (final q in {'$artist ${w.title}'.trim(), '${w.title} $artist'.trim()})
        _post('search', {'query': q, 'params': _videosFilter}),
    ]);
    return parseVideos(pages, w);
  }

  static List<VideoCandidate> parseVideos(List<Map<String, dynamic>> pages, WantedTrack w) {
    final sec = w.durationSec;
    final found = <String, (VideoCandidate, double)>{};
    for (final it in pages.expand((j) => _all(j, 'musicResponsiveListItemRenderer'))) {
      final type = _all(it, 'watchEndpointMusicConfig').firstOrNull?['musicVideoType'];
      if (type != 'MUSIC_VIDEO_TYPE_OMV' && type != 'MUSIC_VIDEO_TYPE_UGC') continue;
      final t = parseTracks({'musicResponsiveListItemRenderer': it}).firstOrNull;
      final id = t?.id, length = t?.durationSec;
      if (t == null || id == null || length == null || found.containsKey(id)) continue;
      final gap = sec == null ? 0 : length - sec;
      if (gap < -60 || gap > 240) continue;
      final (artist, title) = splitVideoTitle(t.title);
      final s = matchScore(
        WantedTrack(title: w.title, artist: w.artist),
        title: title,
        artist: artist ?? t.artist,
        uploader: t.artist,
      );
      if (s < (w.artist.isEmpty ? 0.7 : minMatchScore)) continue;
      final v = VideoCandidate(
        id: id,
        title: t.title,
        channel: t.artist,
        durationSec: length,
        official: type == 'MUSIC_VIDEO_TYPE_OMV',
        inSync: sec != null && gap.abs() <= 2,
      );
      // «Пісня (The Tik Tok Experience)» — особливий випуск, а не сам кліп.
      final special = RegExp(r'[(\[](?!feat|ft)', caseSensitive: false).hasMatch(title);
      found[id] = (v, s + (v.official ? 3 : 0) + (v.inSync ? 1 : 0) - (special ? 1.2 : 0) - gap.abs() / 1000);
    }
    final list = found.values.toList()..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (v, _) in list) v];
  }

  static final _artists = <String, (DateTime, ArtistInfo?)>{};

  /// Профіль виконавця. [knownTitles] — його пісні з бібліотеки: за ними відрізняємо тезок
  /// і впізнаємо «Бумбокс», який на YouTube Music підписаний як «Boombox».
  static Future<ArtistInfo?> artist(String name, {Iterable<String> knownTitles = const []}) async {
    final key = name.trim().toLowerCase();
    final cached = _artists[key];
    if (cached != null && DateTime.now().difference(cached.$1).inHours < 6) return cached.$2;
    final found = parseArtistCards(await _post('search', {'query': name, 'params': _artistsFilter}));
    ArtistInfo? info;
    final exact = found.where((a) => a.title.toLowerCase() == key).toList();
    for (final card in [...exact, ...found.where((a) => !exact.contains(a))].take(3)) {
      final p = parseArtist(await _post('browse', {'browseId': card.id}));
      if (p != null && isSameArtist(p, name, knownTitles)) {
        info = p;
        break;
      }
    }
    if (_artists.length > 60) _artists.remove(_artists.keys.first);
    _artists[key] = (DateTime.now(), info);
    return info;
  }

  /// Усі пісні виконавця (за популярністю) і вся дискографія: на сторінці профілю
  /// YouTube Music показує лише 5 пісень і по 10 релізів.
  static Future<ArtistInfo> artistFull(ArtistInfo a) async {
    if (!a.partial) return a;
    var failed = false;
    Future<List<T>> part<T>(Future<List<T>> Function() load) async {
      try {
        return await load();
      } catch (e) {
        debugPrint('artist details failed: $e');
        failed = true;
        return const [];
      }
    }

    final id = a.songsId;
    final (songs, releases) = await (
      part(() async => id == null ? const <OnlineTrack>[] : await playlistTracks(id)),
      part(
        () async => [
          for (final (browseId, params) in a.moreReleases)
            ..._cards(await _post('browse', {'browseId': browseId, 'params': ?params}), 'MPREb'),
        ],
      ),
    ).wait;
    final seen = <String>{}, seenAlbums = <String>{};
    final full = ArtistInfo(
      name: a.name,
      description: a.description,
      listeners: a.listeners,
      photo: a.photo,
      related: a.related,
      // Та сама пісня буває і в альбомі, і в синглі, і в збірці.
      songs: [
        for (final s in [...songs, ...a.songs])
          if (seen.add('${s.title.toLowerCase().trim()}|${firstArtist(s.artist).toLowerCase()}')) s,
      ],
      albums: [
        for (final r in [...releases, ...a.albums])
          if (seenAlbums.add(r.id)) r,
      ],
    );
    // Неповну відповідь не запам'ятовуємо — наступного разу спробуємо ще.
    if (!failed) {
      for (final e in _artists.entries) {
        if (identical(e.value.$2, a)) {
          _artists[e.key] = (e.value.$1, full);
          break;
        }
      }
    }
    return full;
  }

  /// Треки плейлиста або релізу, сторінка за сторінкою.
  static Future<List<OnlineTrack>> playlistTracks(String id, {int max = 600}) async {
    var page = await _post('browse', {'browseId': id.startsWith('VL') ? id : 'VL$id'});
    final out = parseTracks(page);
    while (out.length < max) {
      final token = _all(page, 'continuationCommand').firstOrNull?['token'];
      if (token is! String) break;
      page = await _post('browse', {'continuation': token});
      final more = parseTracks(page);
      if (more.isEmpty) break;
      out.addAll(more);
    }
    return out;
  }

  static bool isSameArtist(ArtistInfo p, String name, Iterable<String> knownTitles) {
    final k = name.trim().toLowerCase();
    final credited =
        p.name.toLowerCase() == k ||
        p.songs.any((s) => splitArtists(s.artist).any((a) => a.toLowerCase() == k));
    if (knownTitles.isEmpty) return credited;
    final theirs = {for (final s in p.songs) normTitle(s.title)};
    return credited || knownTitles.any((t) => theirs.contains(normTitle(t)));
  }

  static List<ArtistCard> parseArtistCards(Map<String, dynamic> j) => [
    for (final it in _all(j, 'musicResponsiveListItemRenderer'))
      if (it['navigationEndpoint']?['browseEndpoint']?['browseId'] case final String id
          when id.startsWith('UC'))
        ArtistCard(
          id: id,
          title: _text(
            ((it['flexColumns'] as List?)?.firstOrNull
                as Map?)?['musicResponsiveListItemFlexColumnRenderer']?['text'],
          ),
          subtitle: '',
        ),
  ];

  static ArtistInfo? parseArtist(Map<String, dynamic> j) {
    final h = (j['header'] as Map?)?.values.whereType<Map>().firstOrNull;
    if (h == null) return null;
    final more = <String, String?>{};
    for (final shelf in _all(j, 'musicCarouselShelfRenderer')) {
      for (final e in _all(shelf['header'], 'browseEndpoint')) {
        if (e case {'browseId': final String id} when id.startsWith('MPAD')) {
          more['$id ${e['params']}'] = e['params'] as String?;
        }
      }
    }
    final shelf = _all(j, 'musicShelfRenderer').firstOrNull;
    final photo = _thumb(h);
    return ArtistInfo(
      name: _text(h['title']),
      description: _text(h['description']).trim(),
      listeners: _text(h['monthlyListenerCount']),
      photo: photo == null ? null : hiRes(photo, 540),
      songs: shelf == null ? const [] : parseTracks(shelf),
      songsId: shelf?['bottomEndpoint']?['browseEndpoint']?['browseId'] as String?,
      albums: _cards(j, 'MPREb'),
      related: _cards(j, 'UC'),
      moreReleases: [for (final e in more.entries) (e.key.split(' ').first, e.value)],
    );
  }

  /// Картки релізів ([prefix] MPREb) або виконавців (UC) на сторінці.
  static List<ArtistCard> _cards(Map<String, dynamic> j, String prefix) {
    final out = <ArtistCard>[];
    for (final r in _all(j, 'musicTwoRowItemRenderer')) {
      var id = r['navigationEndpoint']?['browseEndpoint']?['browseId'];
      if (id is! String || !id.startsWith(prefix)) continue;
      if (prefix == 'MPREb') id = _all(r, 'watchPlaylistEndpoint').firstOrNull?['playlistId'];
      if (id is! String) continue;
      final thumb = _thumb(r);
      out.add(
        ArtistCard(
          id: id,
          title: _text(r['title']),
          subtitle: _text(r['subtitle']),
          thumb: thumb == null ? null : hiRes(thumb, 360),
        ),
      );
    }
    return out;
  }

  static List<OnlineTrack> parseTracks(Map<String, dynamic> j) {
    final out = <OnlineTrack>[];
    for (final it in _all(j, 'musicResponsiveListItemRenderer')) {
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
      final rest = [
        for (var i = 1; i < cols.length; i++) ...runs(i),
        for (final f in (it['fixedColumns'] as List? ?? const []))
          ...((((f as Map)['musicResponsiveListItemFixedColumnRenderer']?['text']?['runs'] as List?) ??
                  const [])
              .cast<Map>()),
      ];
      for (final r in rest) {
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
          // Виконавець без власної сторінки не має посилання — беремо просто текст.
          artist: artists.isEmpty ? '${runs(1).firstOrNull?['text'] ?? ''}' : artists.join(', '),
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
  /// Кадр із відео сюди не потрапляє: якщо офіційної обкладинки немає — null.
  /// [wanted] — точні назва й виконавець, якщо вони відомі.
  static Future<String?> coverUrl(String videoId, {WantedTrack? wanted}) async {
    try {
      final p = await _post('player', {'videoId': videoId});
      final details = p['videoDetails'] as Map<String, dynamic>?;
      final thumbs = (details?['thumbnail']?['thumbnails'] as List?) ?? const [];
      final best = thumbs.isEmpty ? null : (thumbs.last as Map)['url'] as String?;
      if (best != null && best.contains('googleusercontent.com')) return hiRes(best);
      final title = details?['title'] as String?;
      final author = details?['author'] as String?;
      var w = wanted;
      if (w == null || w.artist.isEmpty) {
        if (title == null) return null;
        final (artist, song) = splitVideoTitle(title);
        final channel = (author ?? '').replaceAll(RegExp(r'\s*-\s*Topic$'), '');
        w = WantedTrack(title: song, artist: artist ?? channel);
      }
      final songs = await search('${firstArtist(w.artist)} ${w.title}'.trim());
      // Обкладинка однакова, хоч би скільки тривав сам ролик.
      final thumb = pickAudio(w, songs, official: false, anyLength: true)?.thumb;
      if (thumb != null && thumb.contains('googleusercontent.com')) return hiRes(thumb);
    } catch (e) {
      debugPrint('ytmusic cover failed: $e');
    }
    return null;
  }
}
