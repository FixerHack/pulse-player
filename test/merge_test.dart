import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pulse/core/paths.dart';
import 'package:pulse/core/settings.dart';
import 'package:pulse/data/db.dart';
import 'package:pulse/data/library.dart';
import 'package:pulse/download/downloader.dart';
import 'package:pulse/sync/exchange.dart';

String h(String c) => c * 40;

/// Джерело, у якому є все, крім [missing].
class _Source implements FileSource {
  final missing = <String>{};
  final asked = <String>[];

  @override
  Future<bool> fetchSong(String hash, String ext, String dest) async {
    asked.add(dest);
    if (missing.contains(hash)) return false;
    await File(dest).writeAsBytes([1, 2, 3]);
    return true;
  }

  @override
  Future<bool> fetchCover(String name, String dest) async {
    asked.add(dest);
    await File(dest).writeAsBytes([1]);
    return true;
  }
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late Library lib;
  late LibraryExchange ex;
  final t0 = DateTime(2026, 1, 1).millisecondsSinceEpoch;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pulse_merge');
    await AppPaths.init(rootOverride: tmp);
    db = AppDatabase();
    lib = Library(db);
    await lib.init();
    ex = LibraryExchange(lib, Settings());
  });
  tearDown(() async {
    lib.dispose();
    await db.close();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Map<String, Object?> track(String hash, {String title = 'T', int? at, String? lyrics, String? cover}) => {
    'h': hash, 'ext': 'mp3', 'title': title, 'artist': 'A', 'addedAt': t0, 'modifiedAt': at ?? t0, //
    'lyrics': lyrics, 'cover': cover,
  };
  Map<String, Object?> manifest(List<Object?> tracks, {List<String>? list, int? listAt}) => {
    'format': LibraryExchange.format,
    'tracks': tracks,
    'playlists': [
      if (list != null) {'name': 'Мікс', 'tracks': list, 'createdAt': t0, 'updatedAt': listAt ?? t0},
    ],
  };
  Future<int> mixLength() async =>
      (await lib.loadEntries((await db.select(db.playlists).get()).single.id)).length;

  test('автоматичні тексти й обкладинки не перемагають правок на іншому пристрої', () async {
    final src = _Source();
    await ex.merge(manifest([track(h('a'), title: 'Стара')]), src);
    final id = (await db.select(db.tracks).get()).single.id;
    await lib.setLyrics(id, 'la la', auto: true);
    await lib.setCover(id, 'x.jpg', auto: true);
    await ex.merge(manifest([track(h('a'), title: 'Виправлена', at: t0 + 60000)]), src);
    final s = (await db.select(db.tracks).get()).single;
    expect(s.title, 'Виправлена');
    expect(s.lyrics, 'la la');
  });

  test('порожні текст і обкладинка заповнюються, навіть якщо чужий запис не новіший', () async {
    final src = _Source();
    await ex.merge(manifest([track(h('a'))]), src);
    await ex.merge(manifest([track(h('a'), title: 'Інша', lyrics: 'текст', cover: 'c.jpg')]), src);
    final s = (await db.select(db.tracks).get()).single;
    expect((s.title, s.lyrics, s.coverFile), ('T', 'текст', 'c.jpg'));
  });

  test('плейлист, якому бракувало треків, доповнюється наступною синхронізацією', () async {
    final src = _Source()..missing.add(h('b'));
    final m = manifest([track(h('a')), track(h('b'))], list: [h('a'), h('b')]);
    await ex.merge(m, src);
    expect(await mixLength(), 1);
    src.missing.clear();
    await ex.merge(m, src);
    expect(await mixLength(), 2);
    // Новіший, але неповний список не вкорочує наявний.
    await ex.merge(manifest([], list: [h('a'), h('c')], listAt: t0 + 60000), src);
    expect(await mixLength(), 2);
  });

  test('шляхи з чужого архіву не виводять за межі бібліотеки', () async {
    final src = _Source();
    await ex.merge(
      manifest([
        track('../../evil'),
        {...track(h('d')), 'ext': r'mp3\..\..\x'},
        track(h('e'), cover: r'..\..\evil.jpg'),
        track(h('f'), cover: '..'),
      ]),
      src,
    );
    expect(lib.songs.map((s) => s.fileHash).toSet(), {h('e'), h('f')});
    expect(lib.songs.every((s) => s.coverFile == null), isTrue);
    for (final d in src.asked) {
      expect(p.isWithin(tmp.path, p.normalize(d)), isTrue, reason: d);
    }
  });

  test('аналіз оновлює екран не після кожного треку, але дані доступні одразу', () async {
    await ex.merge(manifest([track(h('a')), track(h('b'))]), _Source());
    var n = 0;
    lib.addListener(() => n++);
    for (final s in [...lib.songs]) {
      await lib.setAnalysis(s.id, bpm: 120);
    }
    expect(n, 0);
    expect(lib.songs.every((s) => s.bpm == 120), isTrue);
    await lib.setLiked(lib.songs.first.id, true);
    expect(n, 1);
  });

  test('youtu.be з list= питає, чи качати весь плейлист', () {
    expect(Downloader.hasPlaylistChoice('https://youtu.be/dQw4w9WgXcQ?list=PL123'), isTrue);
    expect(Downloader.hasPlaylistChoice('https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123'), isTrue);
    expect(Downloader.hasPlaylistChoice('https://www.youtube.com/playlist?list=PL123'), isFalse);
    expect(Downloader.hasPlaylistChoice('https://youtu.be/dQw4w9WgXcQ'), isFalse);
  });
}
