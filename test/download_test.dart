@Tags(['online'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pulse/core/log.dart';
import 'package:pulse/core/paths.dart';
import 'package:pulse/core/settings.dart';
import 'package:pulse/data/db.dart';
import 'package:pulse/data/library.dart';
import 'package:pulse/download/downloader.dart';
import 'package:pulse/download/tools.dart';
import 'package:pulse/import/importer.dart';
import 'package:pulse/online/ytmusic.dart';
import 'package:pulse/online/finder.dart';

/// Справжні завантаження в тимчасову папку. Потрібні вже встановлені yt-dlp/ffmpeg/deno
/// (%APPDATA%\Pulse\bin) — вони лише копіюються.
void main() {
  final bin = Directory(p.join(Platform.environment['APPDATA'] ?? '', 'Pulse', 'bin'));
  final ready = File(p.join(bin.path, 'yt-dlp.exe')).existsSync();

  late Directory tmp;
  late AppDatabase db;
  late Library lib;
  late Downloader d;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('pulse_dl');
    await AppPaths.init(rootOverride: tmp);
    await AppLog.instance.init();
    await for (final f in bin.list()) {
      if (f is File) await f.copy(p.join(AppPaths.bin.path, p.basename(f.path)));
    }
    final settings = Settings()..ytDlpUpdatedAt = DateTime.now();
    db = AppDatabase();
    lib = Library(db);
    await lib.init();
    d = Downloader(ToolsManager(settings), Importer(lib), lib, settings);
  });
  tearDownAll(() async {
    await d.shutdown();
    lib.dispose();
    await db.close();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  /// Швидкість мережі тест не контролює: чекаємо, доки завантаження просувається.
  Future<void> idle() async {
    var state = '';
    var moved = DateTime.now();
    while (d.busy) {
      final now = d.jobs.map((j) => '${j.status}${j.progress}').join();
      if (now != state) {
        state = now;
        moved = DateTime.now();
      }
      if (DateTime.now().difference(moved).inSeconds > 60) {
        fail(
          'Зависло: ${d.jobs.map((j) => '${j.title} ${j.status} ${j.progress} ${j.note} ${j.error}')}\n'
          '${AppLog.instance.entries.map((e) => e.line).join('\n')}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    for (final j in d.jobs) {
      expect(j.status, DownloadStatus.done, reason: '${j.title}: ${j.error}');
    }
  }

  test(
    'головний ізолят не завмирає під час завантаження',
    () async {
      final tone = File(p.join(tmp.path, 'tone2.mp3'));
      await Process.run(AppPaths.ffmpeg(), [
        '-v', 'error', '-f', 'lavfi', '-i', 'sine=frequency=330:duration=240', '-b:a', '192k', tone.path, //
      ]);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.contentLength = await tone.length();
        req.response.headers.contentType = ContentType('audio', 'mpeg');
        if (req.method != 'HEAD') await req.response.addStream(tone.openRead());
        await req.response.close();
      });
      // Перший прохід компілює код (тести працюють без AOT), міряємо другий.
      for (var pass = 0; pass < 2; pass++) {
        final watch = _StallWatch()..start();
        await d.addUrl('http://127.0.0.1:${server.port}/a$pass.mp3', format: DownloadFormat.original);
        await idle();
        watch.stop();
        await lib.deleteSongs([for (final s in lib.songs) s.id]);
        d.jobs.clear();
        if (pass == 1) expect(watch.worst, lessThan(100));
      }
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'увесь ланцюжок без інтернету: yt-dlp → ffmpeg → бібліотека',
    () async {
      final tone = p.join(tmp.path, 'Test Tone.mp3');
      final r = await Process.run(AppPaths.ffmpeg(), [
        '-v', 'error', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=20', '-b:a', '128k', tone, //
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final f = File(tone);
        req.response.headers.contentType = ContentType('audio', 'mpeg');
        req.response.contentLength = await f.length();
        if (req.method != 'HEAD') await req.response.addStream(f.openRead());
        await req.response.close();
      });
      await d.addUrl('http://127.0.0.1:${server.port}/Test%20Tone.mp3', format: DownloadFormat.original);
      expect(d.analyzeError, isNull);
      await idle();
      final s = lib.songs.single;
      expect(s.durationMs, closeTo(20000, 500));
      expect(File(AppPaths.song(s.fileName)).existsSync(), isTrue);
      // Тимчасові файли прибрано.
      expect(
        Directory(AppPaths.temp.path).listSync().where((e) => p.basename(e.path).startsWith('dl_')),
        isEmpty,
      );
      await lib.deleteSongs([s.id]);
      d.jobs.clear();
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'плейлист за посиланням: наявний трек не качається, але додається; повтор відновлює порядок',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final files = <String, File>{};
      for (final (i, n) in ['one', 'two', 'three'].indexed) {
        final f = files[n] = File(p.join(tmp.path, '$n.mp3'));
        final r = await Process.run(AppPaths.ffmpeg(), [
          '-y', '-f', 'lavfi', '-i', 'sine=frequency=${300 + i * 100}:duration=5', f.path, //
        ]);
        expect(r.exitCode, 0);
      }
      var list = ['one', 'two', 'three'];
      final hits = <String>[];
      server.listen((req) async {
        final res = req.response;
        if (req.uri.path == '/list.xml') {
          res.headers.contentType = ContentType('application', 'rss+xml', charset: 'utf-8');
          res.write(
            '<?xml version="1.0"?><rss version="2.0"><channel><title>Мій плейлист</title>'
            '${list.map((n) => '<item><title>$n</title><link>$base/$n.mp3</link></item>').join()}'
            '</channel></rss>',
          );
        } else {
          final f = files[p.basenameWithoutExtension(req.uri.path)]!;
          res.headers.contentType = ContentType('audio', 'mpeg');
          res.contentLength = await f.length();
          if (req.method == 'GET') {
            hits.add(req.uri.path);
            await res.addStream(f.openRead());
          }
        }
        await res.close();
      });
      // «two» скачано раніше окремо.
      await d.addUrl('$base/two.mp3', format: DownloadFormat.original);
      await idle();
      final two = lib.songs.single.id;
      hits.clear();

      Future<List<String>> names() async {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        final pl = lib.playlists.singleWhere((x) => x.name == 'Мій плейлист');
        return [
          for (final e in await lib.loadEntries(pl.id))
            p.basenameWithoutExtension(lib.byId[e.trackId]!.source!),
        ];
      }

      await d.addUrl('$base/list.xml', format: DownloadFormat.original);
      expect(d.analyzeError, isNull);
      await idle();
      expect(await names(), ['one', 'two', 'three']);
      expect(hits.where((h) => h.contains('two')), isEmpty);
      expect(lib.songs, hasLength(3));

      list = ['three', 'one', 'two'];
      hits.clear();
      await d.addUrl('$base/list.xml', format: DownloadFormat.original);
      await idle();
      expect(await names(), list);
      expect(hits, isEmpty);
      expect(lib.byId.containsKey(two), isTrue);
      await lib.deleteSongs([for (final s in lib.songs) s.id]);
      await lib.deletePlaylist(lib.playlists.singleWhere((x) => x.name == 'Мій плейлист').id);
      d.jobs.clear();
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'звук із кліпу замінюється студійним записом із квадратною обкладинкою',
    () async {
      final f = File(p.join(tmp.path, 'clip.mp3'));
      await Process.run(AppPaths.ffmpeg(), [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=200:duration=6',
        f.path,
      ]);
      final id = await Importer(lib).importWithOverride(
        f.path,
        MetadataOverride(
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          source: 'https://www.youtube.com/watch?v=4NRXx6U8ABQ',
        ),
      );
      final pid = await lib.createPlaylist('Кліпи', [id!]);
      expect(d.clipSongs.map((s) => s.id), [id]);
      await d.restoreAudio();
      await idle();
      await Future<void>.delayed(const Duration(seconds: 1));
      final s = lib.byId[id]!;
      expect(lib.songs, hasLength(1));
      expect(s.source, isNot(contains('4NRXx6U8ABQ')));
      expect(s.durationMs ~/ 1000, inInclusiveRange(198, 205));
      expect(s.album, isNotEmpty);
      expect(File(AppPaths.cover(s.coverFile)!).existsSync(), isTrue);
      expect((await lib.loadEntries(pid)).single.trackId, id);
      expect(d.clipSongs, isEmpty);
      await lib.deleteSongs([id]);
      d.jobs.clear();
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(seconds: 150)),
  );

  test(
    'концертний запис із пошуку качається сам, а не альбомна версія',
    () async {
      await d.addTrack(
        OnlineTrack(
          source: 'YouTube',
          url: 'https://www.youtube.com/watch?v=F_U_bT27SGk',
          id: 'F_U_bT27SGk',
          title: 'Гой еси (LIVE @ Москва, Музеон)',
          artist: 'Noize MC',
          durationSec: 248,
        ),
      );
      await idle();
      final s = lib.songs.single;
      expect(s.source, contains('F_U_bT27SGk'));
      expect(s.durationMs ~/ 1000, inInclusiveRange(245, 250));
      await d.restoreAudio();
      await idle();
      expect(lib.byId[s.id]!.source, contains('F_U_bT27SGk'));
      await lib.deleteSongs([s.id]);
      d.jobs.clear();
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'Spotify → YouTube Music → бібліотека; повтор не качає вдруге; SoundCloud за назвою',
    () async {
      final watch = _StallWatch()..start();

      const url = 'https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT';
      await d.addUrl(url, format: DownloadFormat.original);
      expect(d.analyzeError, isNull);
      await idle();
      final s = lib.songs.single;
      expect(s.title, contains('Never Gonna Give You Up'));
      expect(s.artist, 'Rick Astley');
      expect(s.coverFile, isNotNull);
      expect((s.durationMs / 1000 - 213).abs(), lessThan(8));

      await d.addUrl(url, format: DownloadFormat.original);
      await idle();
      expect(lib.songs.length, 1);
      expect(d.analyzeInfo, contains('уже є в бібліотеці'));

      final found = await OnlineFinder.soundcloud('daft punk around the world', limit: 5);
      expect(found, isNotEmpty);
      final t = found.firstWhere((t) => (t.durationSec ?? 999) < 480);
      await d.addTrack(t, format: DownloadFormat.original);
      await idle();
      expect(lib.idBySource(t.url), isNotNull);

      watch.stop();
      expect(watch.worst, lessThan(250));
    },
    skip: ready ? false : 'немає yt-dlp',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

/// Найдовша пауза циклу подій, поки працює завантажувач.
class _StallWatch {
  int worst = 0;
  bool _on = false;

  Future<void> start() async {
    _on = true;
    final sw = Stopwatch()..start();
    var last = 0;
    while (_on) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final gap = sw.elapsedMilliseconds - last;
      last = sw.elapsedMilliseconds;
      if (gap > worst) worst = gap;
      // ignore: avoid_print
      if (gap > 80)
        print('пауза $gap мс після: ${AppLog.instance.entries.lastOrNull?.line.split('\n').first}');
    }
  }

  void stop() {
    _on = false;
    // ignore: avoid_print
    print('найдовша пауза: $worst мс');
  }
}
