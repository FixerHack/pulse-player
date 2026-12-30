@Tags(['online'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/online/finder.dart';
import 'package:pulse/online/match.dart';
import 'package:pulse/online/spotify.dart';
import 'package:pulse/online/ytmusic.dart';
import 'package:pulse/video/video_frames.dart';

/// Мережеві тести (запуск: flutter test --tags online).
void main() {
  test('кліп замінюється студійним треком, а аудіотрек лишається', () async {
    final a = await YtMusic.audioFor('4NRXx6U8ABQ');
    expect(a.track?.title, 'Blinding Lights');
    expect(a.track!.durationSec, inInclusiveRange(198, 205));
    expect((await YtMusic.audioFor('lYBUbBu4W08')).isAudio, isTrue);
    // Концерт із назвою, яку YouTube Music скорочує, лишається собою.
    final live = await YtMusic.audioFor('F_U_bT27SGk');
    expect(live.isAudio, isFalse);
    expect(live.track, isNull);
    expect(live.clip?.title, contains('LIVE'));
  });

  test('пошук YouTube Music повертає пісні з виконавцем, тривалістю й обкладинкою', () async {
    final r = await YtMusic.search('бумбокс вахтерам');
    expect(r, isNotEmpty);
    final first = r.first;
    expect(first.id, isNotNull);
    expect(first.title.toLowerCase(), contains('вахтер'));
    expect(first.artist.toLowerCase(), contains('бумбокс'));
    expect(first.durationSec, greaterThan(60));
    expect(first.thumb, contains('w544-h544'));
  });

  test('якісна обкладинка за id відео', () async {
    final url = await YtMusic.coverUrl('pqIbm7H6E1w');
    expect(url, isNotNull);
    expect(url, contains('w1200-h1200'));
  });

  test('профіль виконавця: фото, біографія, пісні, альбоми, схожі', () async {
    final a = await YtMusic.artist('Бумбокс');
    expect(a, isNotNull);
    expect(a!.photo, startsWith('http'));
    expect(a.description, isNotEmpty);
    expect(a.listeners, isNotEmpty);
    expect(a.songs.length, greaterThanOrEqualTo(5));
    expect(a.songs.first.artist, isNotEmpty);
    expect(a.albums.first.id, startsWith('OLAK5uy_'));
    expect(a.related.length, greaterThan(3));

    final full = await YtMusic.artistFull(a);
    expect(full.songs.length, greaterThan(50));
    expect(full.albums.length, greaterThan(a.albums.length));
    expect(full.partial, isFalse);
    // Без повторів і з усіма даними для завантаження.
    expect({for (final s in full.songs) s.url}.length, full.songs.length);
    expect(full.songs.where((s) => s.title.isEmpty || s.artist.isEmpty), isEmpty);
    expect(identical(await YtMusic.artist('Бумбокс'), full), isTrue);

    final release = await YtMusic.playlistTracks(full.albums.first.id);
    expect(release, isNotEmpty);
  });

  test('вигаданого виконавця профіль не підміняє чужим', () async {
    expect(await YtMusic.artist('Зовсім Вигаданий Гурт Хzqw 9931', knownTitles: ['Пісня-якої-нема']), isNull);
  });

  test('Spotify: трек і альбом читаються, трек знаходиться на YouTube Music', () async {
    final t = await Spotify.fetch('https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT');
    expect(t.tracks.single.artist, contains('Rick Astley'));
    final m = await OnlineFinder.match(t.tracks.single);
    expect(m, isNotNull);
    expect(normTitle(m!.title), contains('never gonna give you up'));
    final al = await Spotify.fetch('https://open.spotify.com/album/4m2880jivSbbyEGAKfITCa');
    expect(al.tracks.length, greaterThan(5));
  });

  test('відео: для «аудіотреку» знаходиться офіційний кліп тієї ж тривалості', () async {
    const w = WantedTrack(title: 'Never Gonna Give You Up', artist: 'Rick Astley', durationSec: 214);
    final v = await YtMusic.videosFor(w);
    expect(v.first.id, 'dQw4w9WgXcQ');
    expect(v.first.official && v.first.inSync, isTrue);
    expect(
      await YtMusic.videosFor(const WantedTrack(title: 'Яхвцукен', artist: 'Нема Такого', durationSec: 100)),
      isEmpty,
    );
  });

  test('статичний ролик відрізняється від справжнього відео', () async {
    expect(await motionOf('dQw4w9WgXcQ'), greaterThan(minMotion));
    expect(await motionOf('x_qzEwGnQxQ'), lessThan(minMotion));
  });

  test('обкладинка — офіційна, а не кадр із відео', () async {
    for (final id in ['4NRXx6U8ABQ', 'lYBUbBu4W08']) {
      expect(await YtMusic.coverUrl(id), contains('googleusercontent.com'), reason: id);
    }
    // Цієї пісні серед записів YouTube Music немає: чужу обкладинку не беремо, а кадр із відео підставить уже завантажувач.
    expect(await YtMusic.coverUrl('x_qzEwGnQxQ'), isNull);
  });

  test('Тихий огонек: без гачі, каверів і чужих пісень', () async {
    const w = WantedTrack(title: 'Тихий огонек', artist: 'Високосный год', durationSec: 257);
    final v = await YtMusic.videosFor(w);
    expect(v, isNotEmpty);
    expect(v.where((x) => x.title.toLowerCase().contains(RegExp('gachi|cover|remix'))), isEmpty);
  });
}
