import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/download/downloader.dart';
import 'package:pulse/online/finder.dart';
import 'package:pulse/online/match.dart';
import 'package:pulse/online/spotify.dart';
import 'package:pulse/online/ytmusic.dart';

OnlineTrack t(String title, String artist, int sec, [String id = 'x']) => OnlineTrack(
  source: 's',
  url: 'https://youtu.be/$id',
  id: id,
  title: title,
  artist: artist,
  durationSec: sec,
);

void main() {
  group('збіг треків', () {
    const w = WantedTrack(title: 'Вахтерам', artist: 'Бумбокс', durationSec: 240);
    test('обирає оригінал, а не ремікс, кавер чи живий запис', () {
      final b = OnlineFinder.best(w, [
        t('Вахтерам (Remix)', 'Бумбокс', 239, 'remix'),
        t('Вахтерам (Live)', 'Бумбокс', 241, 'live'),
        t('Вахтерам', 'Хтось Інший', 241, 'cover'),
        t('Вахтерам', 'Бумбокс', 241, 'ok'),
      ]);
      expect(b?.id, 'ok');
    });
    test('відкидає інші пісні та зовсім іншу тривалість', () {
      expect(OnlineFinder.best(w, [t('Та що', 'Бумбокс', 240), t('Вахтерам', 'Бумбокс', 300)]), isNull);
    });
    test('виконавець латиницею не заважає, якщо збіглися назва й тривалість', () {
      expect(OnlineFinder.best(w, [t('Вахтерам', 'Boombox', 240, 'lat')])?.id, 'lat');
    });
    test('без оригіналу краще нічого, ніж переробка', () {
      for (final x in [
        t('Вахтерам (Gachi Remix)', 'Бумбокс', 240),
        t('♂ Вахтерам ♂', 'Бумбокс', 240),
        t('Вахтерам (Right Version)', 'Бумбокс', 240),
        t('Вахтерам гачі', 'Бумбокс', 240),
        t('Вахтерам гачиремикс', 'Бумбокс', 240),
        t('Вахтерам ремікс', 'Бумбокс', 240),
        t('Вахтерам (speed up)', 'Бумбокс', 240),
        t('Вахтерам [Mashup]', 'Бумбокс', 240),
        t('Вахтерам', 'Хтось Інший', 240),
        OnlineTrack(
          source: 'YouTube',
          url: 'u',
          title: 'Вахтерам',
          artist: 'Бумбокс',
          uploader: 'Gachi Music',
          durationSec: 240,
        ),
      ]) {
        expect(OnlineFinder.best(w, [x]), isNull, reason: '${x.title} / ${x.artist} / ${x.uploader}');
      }
      // Позначка не губиться, навіть якщо стоїть у дужках зі словом «video».
      final (artist, title) = splitVideoTitle('Бумбокс - Вахтерам (Gachi Remix Video) | HD');
      expect(OnlineFinder.best(w, [t(title, artist!, 240)]), isNull);
    });
    test('просили ремікс — качаємо саме його', () {
      const r = WantedTrack(title: 'Song - Alan Walker Remix', artist: 'Singer', durationSec: 200);
      final b = OnlineFinder.best(r, [
        t('Song', 'Singer', 200, 'original'),
        t('Song (Other Guy Remix)', 'Singer', 200, 'other'),
        t('Song (Alan Walker Remix)', 'Singer', 201, 'ok'),
      ]);
      expect(b?.id, 'ok');
      const g = WantedTrack(title: 'Song (Gachi Remix)', artist: 'Singer', durationSec: 200);
      expect(
        OnlineFinder.best(g, [
          t('Song', 'Singer', 200, 'o'),
          t('Song ♂ gachi remix', 'Singer', 200, 'g'),
        ])?.id,
        'g',
      );
    });
    test('звичайні відмінності в назвах не заважають', () {
      bool ok(WantedTrack w, OnlineTrack x) => OnlineFinder.best(w, [x]) != null;
      expect(
        ok(const WantedTrack(title: 'Halo', artist: 'Beyoncé', durationSec: 261), t('Halo', 'Beyonce', 262)),
        isTrue,
      );
      expect(
        ok(
          const WantedTrack(title: 'Live and Let Die', artist: 'Wings', durationSec: 193),
          t('Live and Let Die (Remastered)', 'Wings', 193),
        ),
        isTrue,
      );
      expect(
        ok(
          const WantedTrack(title: 'Bohemian Rhapsody - Remastered 2011', artist: 'Queen', durationSec: 354),
          t('Bohemian Rhapsody', 'Queen', 355),
        ),
        isTrue,
      );
      expect(
        ok(
          const WantedTrack(title: 'Song', artist: 'Rick Astley', durationSec: 200),
          t('Song', 'RickAstleyVEVO', 200),
        ),
        isTrue,
      );
      expect(
        ok(
          const WantedTrack(title: 'Song', artist: 'A Band, Guest', durationSec: 200),
          t('Song (feat. Guest)', 'Guest', 200),
        ),
        isTrue,
      );
      expect(
        ok(
          const WantedTrack(title: 'Song - Live', artist: 'Band', durationSec: 200),
          OnlineTrack(
            source: 's',
            url: 'u',
            title: 'Song',
            artist: 'Band',
            album: 'Live at Wembley',
            durationSec: 200,
          ),
        ),
        isTrue,
      );
    });
    test('той самий ролик не пропонується як заміна самому собі', () {
      expect(OnlineFinder.best(w, [t('Вахтерам', 'Бумбокс', 240, 'bad')], excludeId: 'bad'), isNull);
    });
  });

  test('замість кліпу береться студійний запис', () {
    const clip = WantedTrack(title: 'Blinding Lights', artist: 'The Weeknd', durationSec: 263);
    final songs = [
      t('Blinding Lights (Remix)', 'The Weeknd', 225, 'remix'),
      t('Blinding Lights (Live)', 'The Weeknd', 250, 'live'),
      t('Blinding Lights', 'Cover Band', 263, 'cover'),
      t('Blinding Lights', 'The Weeknd', 200, 'ok'),
    ];
    expect(YtMusic.pickAudio(clip, songs, official: true)?.id, 'ok');
    // Не офіційне відео іншої тривалості — інший запис, лишаємо те, що дали.
    expect(YtMusic.pickAudio(clip, songs, official: false), isNull);
    const gachi = WantedTrack(title: 'Blinding Lights (Gachi Remix)', artist: 'The Weeknd', durationSec: 200);
    expect(YtMusic.pickAudio(gachi, songs, official: false), isNull);
    const ft = WantedTrack(title: 'Starboy ft. Daft Punk', artist: 'The Weeknd', durationSec: 274);
    expect(YtMusic.pickAudio(ft, [t('Starboy', 'The Weeknd, Daft Punk', 231, 's')], official: true)?.id, 's');
  });

  test('різні версії тієї самої назви не плутаються', () {
    expect(sameVariant('Love Story', "Love Story (Taylor's Version)"), isFalse);
    expect(sameVariant('Song (A1 Remix)', 'Song (Other Remix)'), isFalse);
    expect(sameVariant('Song (Other Remix)', 'Song - Other Remix'), isTrue);
    expect(sameVariant('Song', 'Song (Phonk)'), isFalse);
    expect(normTitle('Bohemian Rhapsody - Remastered 2011'), normTitle('Bohemian Rhapsody'));
    expect(normTitle('Тихий огонёк'), normTitle('Тихий огонек'));
    expect(splitVideoTitle('Гурт - Пісня Official Music Video').$2, 'Пісня');
    expect(splitVideoTitle('Гурт - Пісня (Офіційний кліп)').$2, 'Пісня');
    expect(splitVideoTitle('India Arie - Video').$2, 'Video');
    // Гурт, чия назва схожа на позначку версії.
    expect(
      otherVersion(
        const WantedTrack(title: 'Song', artist: 'Live'),
        title: 'Song',
        artist: 'Live',
      ),
      isFalse,
    );
  });

  test('замість гачі-ремікса знаходиться підписаний оригінал будь-якої тривалості', () {
    const w = WantedTrack(title: 'Тихий огонек', artist: 'Високосный год', durationSec: 225);
    final songs = [
      t('Тихий огонёк (Remix)', 'Високосный год', 225, 'r'),
      t('Тихий огонёк', 'Високосный год', 257, 'ok'),
    ];
    expect(YtMusic.pickAudio(w, songs, official: false), isNull);
    expect(YtMusic.pickAudio(w, songs, official: false, anyLength: true)?.id, 'ok');
  });

  test('назва відео розбирається на виконавця й пісню', () {
    expect(splitVideoTitle('Rick Astley - Never Gonna Give You Up (Official Video) [4K]'), (
      'Rick Astley',
      'Never Gonna Give You Up',
    ));
    expect(splitVideoTitle('Просто назва'), (null, 'Просто назва'));
    expect(splitVideoTitle('A – B (feat. C)'), ('A', 'B (feat. C)'));
  });

  test('ключі джерел: одне відео в різних посиланнях', () {
    expect(sourceKey('https://youtu.be/abc123?t=5'), 'abc123');
    expect(sourceKey('https://music.youtube.com/watch?v=abc123&list=RD'), 'abc123');
    expect(sourceKey('https://www.soundcloud.com/A/b?si=1'), 'soundcloud.com/a/b');
    expect(sourceKey(r'C:\music\a.mp3'), isNull);
  });

  test('теги завантаженого треку', () {
    final a = Downloader.describe({'title': 'Гурт - Пісня (Official Video)', 'uploader': 'Лейбл'}, null);
    expect((a.title, a.artist), ('Пісня', 'Гурт'));
    final b = Downloader.describe({'title': 'Пісня', 'uploader': 'Гурт - Topic'}, null);
    expect((b.title, b.artist), ('Пісня', 'Гурт'));
    final c = Downloader.describe({
      'title': 'x',
      'album': 'Альбом',
    }, const WantedTrack(title: 'Назва', artist: 'А, Б'));
    expect((c.title, c.artist, c.album), ('Назва', 'А', 'Альбом'));
  });

  test('посилання Spotify', () {
    expect(Spotify.parse('https://open.spotify.com/intl-uk/track/4cOdK2wGLETKBW3PvgPWqT?si=1'), (
      'track',
      '4cOdK2wGLETKBW3PvgPWqT',
    ));
    expect(Spotify.parse('spotify:album:1DFixLWuPkv3KT3TnV35m3')?.$1, 'album');
    expect(Spotify.parse('https://open.spotify.com/artist/1DFixLWuPkv3KT3TnV35m3'), isNull);
    expect(Spotify.isSpotifyUrl('https://youtube.com/watch?v=1'), isFalse);
  });

  test('сторінка Spotify розбирається на треки', () {
    String page(Object entity) =>
        '<script id="__NEXT_DATA__" type="application/json">${jsonEncode({
          'props': {
            'pageProps': {
              'state': {
                'data': {'entity': entity},
              },
            },
          },
        })}</script>';
    final album = Spotify.parseEmbed(
      page({
        'type': 'album',
        'title': 'Альбом',
        'trackList': [
          {'title': 'Раз', 'subtitle': 'А,\u00a0Б', 'duration': 200400},
          {'title': '', 'subtitle': '', 'duration': 0},
        ],
      }),
    );
    expect(album.tracks.single.artist, 'А, Б');
    expect(album.tracks.single.durationSec, 200);
    expect(album.tracks.single.album, 'Альбом');
    expect(() => Spotify.parseEmbed('<html></html>'), throwsFormatException);
  });

  test('особливі версії впізнаються за назвою', () {
    for (final t in const [
      'Noize MC — Гой еси (LIVE @ Москва, Музеон)',
      'The Unforgiven (Gachi Remix)',
      'Metallica - The Unforgiven (Hardstyle)',
      'The Unforgiven (Right Version)',
      'Song (DJ X Edit)',
      'Song [Techno Version]',
      'Гурт - Пісня - Rock Version',
      'Song (slowed + reverb)',
    ]) {
      expect(isSpecialVersion(t), isTrue, reason: t);
    }
    for (final t in const [
      'Metallica: The Unforgiven (Official Music Video)',
      'The Animals - House of the Rising Sun',
      'George Michael - Careless Whisper (Remastered - Official Audio)',
      'DJ Asul - MATADORA (Lyrics)',
      'NILETTO - Любимка - Танец',
      'Song (Original Mix)',
      'Song (Radio Edit)',
      'Rock You Like a Hurricane',
      'Артур Пирожков "#какчелентано"',
    ]) {
      expect(isSpecialVersion(t), isFalse, reason: t);
    }
  });

  test('офіційний реліз, підписаний іншою абеткою, — той самий трек', () {
    double score(String wt, String wa, int ws, String t, String a, int s) => matchScore(
      WantedTrack(title: wt, artist: wa, durationSec: ws),
      title: t,
      artist: a,
      durationSec: s,
    );
    for (final (wt, wa, ws, t, a, s) in const [
      ('ДУЛО', 'MORGENSHTERN', 126, 'DULO', 'MORGENSHTERN', 127),
      ('Плачь, детка!', 'Arthur Pirozhkov', 177, 'Plach`, Detka!', 'Arthur Pirozhkov', 178),
      ('Плачь, детка!', 'Артур Пирожков', 177, 'Plach`, Detka!', 'Arthur Pirozhkov', 178),
      ('Обійми', 'Океан Ельзи', 225, 'Obiymy', 'Okean Elzy', 225),
      ('Вахтерам', 'Бумбокс', 241, 'Vakhteram', 'Boombox', 240),
      ('Чёрный русский', 'MORGENSHTERN', 140, 'Chyornyy russkiy', 'MORGENSHTERN', 140),
      ('Я не танцую', 'Stas Kostyushkin', 200, 'Ya ne tantsuyu', 'Stas Kostyushkin', 200),
      ('Зацепила', 'Arthur Pirozhkov', 219, 'Zacepila', 'Arthur Pirozhkov', 220),
      ('Женщина', 'Кино', 200, 'Zhenshchina', 'Kino', 200),
      ('DULO', 'MORGENSHTERN', 126, 'ДУЛО', 'MORGENSHTERN', 127),
    ]) {
      expect(score(wt, wa, ws, t, a, s), greaterThan(minMatchScore), reason: '$wt → $t');
    }
    // Інша пісня, інший виконавець, ремікс, інша тривалість — ні.
    expect(score('ДУЛО', 'MORGENSHTERN', 126, 'OPA', 'MORGENSHTERN', 126), 0);
    expect(score('ДУЛО', 'MORGENSHTERN', 126, 'DULO', 'Someone', 200), 0);
    expect(score('ДУЛО', 'MORGENSHTERN', 126, 'DULO (Remix)', 'MORGENSHTERN', 126), 0);
    expect(score('ДУЛО', 'MORGENSHTERN', 126, 'DULO', 'MORGENSHTERN', 180), 0);
    // Однією абеткою порівнюємо точно.
    expect(score('Год', 'Кино', 200, 'Ход', 'Кино', 200), 0);
    expect(sameName('год', 'ход'), isFalse);
    expect(sameName('ДУЛО', 'dulo'), isTrue);
  });
}
