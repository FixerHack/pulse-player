import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/core/paths.dart';
import 'package:pulse/core/settings.dart';
import 'package:pulse/data/db.dart';
import 'package:pulse/data/library.dart';
import 'package:pulse/download/downloader.dart';
import 'package:pulse/download/tools.dart';
import 'package:pulse/import/importer.dart';

TracksCompanion track(String hash, String title, {String artist = 'Гурт', DateTime? added, String? source}) =>
    TracksCompanion.insert(
      title: title,
      artist: Value(artist),
      fileName: '$hash.mp3',
      fileHash: hash,
      fileSize: 1,
      format: 'mp3',
      durationMs: const Value(200000),
      source: Value(source),
      addedAt: added ?? DateTime(2026),
    );

void main() {
  late Directory tmp;
  late AppDatabase db;
  late Library lib;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pulse_lib');
    await AppPaths.init(rootOverride: tmp);
    db = AppDatabase();
    lib = Library(db);
    await lib.init();
  });
  tearDown(() async {
    lib.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('новий трек доступний одразу після додавання', () async {
    final a = await lib.insertSong(track('a', 'Стара', added: DateTime(2020)));
    final b = await lib.insertSong(
      track('b', 'Нова', added: DateTime(2026), source: 'https://youtu.be/vid1'),
    );
    final c = await lib.insertSong(track('c', 'Середня', added: DateTime(2023)));
    expect(lib.songs.map((s) => s.id), [b, c, a]);
    expect(lib.songByHash('b')?.id, b);
    expect(lib.idBySource('https://music.youtube.com/watch?v=vid1'), b);
    expect(lib.findSame('нова (feat. X)', 'Гурт, Ще хтось', 203)?.id, b);
    expect(lib.findSame('Нова', 'Гурт', 260), isNull);
  });

  test('ДУЛО і DULO — той самий трек у бібліотеці', () async {
    final a = await lib.insertSong(track('a', 'DULO', artist: 'MORGENSHTERN'));
    expect(lib.findSame('ДУЛО', 'MORGENSHTERN', 201)?.id, a);
    expect(lib.findSame('ДУЛО', 'Інший', 201), isNull);
  });

  test('злиття дублікатів не лишає треку в плейлисті двічі', () async {
    final a = await lib.insertSong(track('a', 'DULO')), b = await lib.insertSong(track('b', 'ДУЛО'));
    final p = await lib.createPlaylist('П');
    await lib.addToPlaylist(p, [a]);
    await lib.addToPlaylist(p, [b]);
    await lib.mergeDuplicates(a, [b]);
    final rows = await db.select(db.playlistEntries).get();
    expect(rows.map((e) => e.trackId), [a]);
  });

  test('база від 0.4.2 без modified_at лагодиться під час відкриття', () async {
    final id = await lib.insertSong(track('a', 'Пісня'));
    await db.customStatement('ALTER TABLE tracks DROP COLUMN modified_at');
    lib.dispose();
    await db.close();
    db = AppDatabase();
    lib = Library(db);
    await lib.init();
    expect(lib.byId[id]?.title, 'Пісня');
    await lib.setLiked(id, true);
    expect((await db.select(db.tracks).getSingle()).liked, isTrue);
  });

  test('зміни треку збігаються в пам\'яті й у базі', () async {
    final id = await lib.insertSong(track('a', 'Пісня'));
    await lib.setLiked(id, true);
    await lib.markPlayed(id);
    await lib.setAnalysis(id, bpm: 120.5, key: '8A', loudness: -11.25, durationMs: 201000);
    await lib.setLyrics(id, 'текст "лапки"');
    await lib.editSong(
      id,
      SongEdit(title: ' Інша ', artist: 'Б', album: 'Альбом', albumArtist: '', genre: '', year: null),
    );
    final mem = lib.byId[id]!;
    final row = await (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingle();
    for (final s in [mem, row]) {
      expect(
        [s.title, s.artist, s.liked, s.playCount, s.bpm, s.musicalKey, s.loudness, s.durationMs, s.lyrics],
        ['Інша', 'Б', true, 1, 120.5, '8A', -11.25, 201000, 'текст "лапки"'],
      );
    }
    expect(lib.findArtist('б')?.songs.single.id, id);
    expect(lib.albums.single.name, 'Альбом');
  });

  test('порядок плейлиста записується повністю', () async {
    final ids = [
      for (final h in ['a', 'b', 'c']) await lib.insertSong(track(h, h)),
    ];
    final pid = await lib.createPlaylist('П', ids);
    final e = await lib.loadEntries(pid);
    await lib.setPlaylistOrder(pid, [e[2], e[0], e[1]]);
    expect((await lib.loadEntries(pid)).map((x) => x.trackId), [ids[2], ids[0], ids[1]]);
  });

  test('скачаний плейлист: наявні треки додаються, повторна вставка відновлює порядок', () async {
    final settings = Settings();
    final d = Downloader(ToolsManager(settings), Importer(lib), lib, settings);
    final a = await lib.insertSong(track('a', 'Перша', source: 'https://youtu.be/vid_a'));
    // Файл із комп'ютера: посилання немає, впізнаємо за назвою, виконавцем і тривалістю.
    final b = await lib.insertSong(track('b', 'Друга'));
    final c = await lib.insertSong(track('c', 'Третя', source: 'https://soundcloud.com/x/c'));
    final mine = await lib.insertSong(track('m', 'Моя'));

    Map<String, dynamic> entry(String title, int sec) => {'title': title, 'channel': 'Гурт', 'duration': sec};
    int? owned(Map<String, dynamic> e, String v) => d.ownedEntry(e, 'https://www.youtube.com/watch?v=$v');
    expect(owned(entry('Будь-що', 10), 'vid_a'), a);
    expect(owned(entry('Гурт - Друга (Official Video)', 203), 'x1'), b);
    expect(owned(entry('Друга', 200), 'x2'), b);
    expect(owned(entry('Друга (Live)', 200), 'x3'), isNull);
    expect(owned(entry('Друга', 260), 'x4'), isNull);
    expect(owned({'title': 'Друга', 'channel': 'Гурт'}, 'x5'), isNull);

    final pid = await lib.createPlaylist('П', [mine, c]);
    Future<List<int>> ids() async => [for (final e in await lib.loadEntries(pid)) e.trackId];
    await d.fillPlaylist(pid, {a: 0, b: 1, c: 2});
    expect(await ids(), [a, b, c, mine]);
    // Користувач перемішав, а в джерелі порядок змінився — після вставки стає як у джерелі.
    final e = await lib.loadEntries(pid);
    await lib.setPlaylistOrder(pid, [e[3], e[2], e[0], e[1]]);
    await d.fillPlaylist(pid, {b: 0, c: 1, a: 2});
    expect(await ids(), [b, c, a, mine]);
    await d.fillPlaylist(pid, {b: 0, c: 1, a: 2});
    expect(await ids(), [b, c, a, mine]);
    d.dispose();
  });

  test('заміна файлу зберігає плейлист, «улюблене» й назву', () async {
    final a = await lib.insertSong(track('old', 'Моя назва', source: 'https://youtu.be/clip'));
    final b = await lib.insertSong(track('other', 'Інша'));
    await lib.setLiked(a, true);
    final pid = await lib.createPlaylist('П', [a, b]);
    final f = await lib.insertSong(track('new', 'Назва зі студії', source: 'https://youtu.be/audio'));
    await File(AppPaths.song(lib.byId[a]!.fileName)).writeAsString('x');
    final oldFile = File(AppPaths.song(lib.byId[a]!.fileName));
    await lib.replaceAudio(a, f);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(lib.songs.map((s) => s.id).toSet(), {a, b});
    final s = lib.byId[a]!;
    expect([s.title, s.liked, s.fileHash, s.source], ['Моя назва', true, 'new', 'https://youtu.be/audio']);
    expect((await lib.loadEntries(pid)).map((e) => e.trackId), [a, b]);
    expect(lib.idBySource('https://youtu.be/audio'), a);
    expect(lib.idBySource('https://youtu.be/clip'), isNull);
    expect(lib.songByHash('old'), isNull);
    expect(oldFile.existsSync(), isFalse);
  });

  test('база версії 2 оновлюється: з\'являється modified_at', () async {
    await lib.insertSong(track('a', 'Пісня'));
    await db.customStatement('ALTER TABLE tracks DROP COLUMN modified_at');
    await db.customStatement('PRAGMA user_version = 2');
    lib.dispose();
    await db.close();
    db = AppDatabase();
    lib = Library(db);
    await lib.init();
    await lib.setLiked(lib.songs.single.id, true);
    expect(lib.songs.single.modifiedAt, isNotNull);
    final v = await db.customSelect('PRAGMA user_version', variables: const <Variable>[]).getSingle();
    expect(v.data.values.single, 3);
  });

  test('спільний трек є в профілі кожного виконавця, перейменування не псує решту', () async {
    final both = await lib.insertSong(track('a', 'Злива', artist: 'Бумбокс, Jamala'));
    final own = await lib.insertSong(track('b', 'Люди', artist: 'Бумбокс'));
    expect(lib.findArtist('бумбокс')!.songs.map((s) => s.id).toSet(), {both, own});
    expect(lib.findArtist('Jamala')!.songs.single.id, both);
    expect(lib.findArtist('Бумбокс, Jamala')!.songs.single.id, both);

    await lib.saveHistory(null, both, DateTime(2026), 60000);
    await lib.saveHistory(null, own, DateTime(2026), 5000);
    expect(await lib.listenedMs({both, own}), 65000);
    expect(await lib.listenedMs({own}), 5000);

    await lib.renameArtist('Бумбокс', 'Boombox');
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(lib.byId[both]!.artist, 'Boombox, Jamala');
    expect(lib.byId[own]!.artist, 'Boombox');
  });
}
