import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/atomic_file.dart';
import '../core/format.dart';
import '../core/log.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/proc.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import '../import/importer.dart';
import '../online/finder.dart';
import '../online/match.dart';
import '../online/spotify.dart';
import '../online/ytmusic.dart';
import 'tools.dart';

enum DownloadStatus { queued, fetching, downloading, converting, importing, done, failed, canceled }

class DownloadJob extends ChangeNotifier {
  DownloadJob({required this.url, required this.format, this.title, this.playlistId, this.wanted})
    : requestedUrl = url;

  /// Що просив користувач: за ним рядок пошуку впізнає своє завантаження навіть після заміни.
  final String requestedUrl;

  /// Може замінитися на знайдену альтернативу, якщо оригінал недоступний.
  /// Порожнє, поки трек зі Spotify ще не знайдено на YouTube Music.
  String url;

  /// Відомі наперед дані (пошук, Spotify) — вони точніші за назву відео.
  final WantedTrack? wanted;

  /// Місце в плейлисті-джерелі.
  int? order;
  final DownloadFormat format;

  /// Якщо трек належить до завантаженого плейлиста — куди його додати.
  final int? playlistId;
  String? playlistName;
  String? title;
  String? artist;
  String? thumbnail;
  DownloadStatus status = DownloadStatus.queued;
  double progress = 0;
  String? speed;
  String? eta;
  String? error;
  int? trackId;
  int attempt = 0;

  /// Скільки разів трек уже переносили в кінець черги після тимчасової помилки (макс. 2).
  int requeues = 0;

  /// Канал і тривалість з плейлиста — для пошуку заміни, якщо відео недоступне.
  String? channel;
  int? durationSec;
  bool replaced = false;

  /// Чи вже шукали студійний запис замість кліпу.
  bool _audioChecked = false;

  /// Кліп, замість якого качаємо студійний запис: повертаємося до нього, якщо запис недоступний.
  String? _clipUrl;

  /// Трек бібліотеки, якому треба замінити файл (звук із відео → студійний запис).
  int? replaces;
  String? note;
  BgProcess? _process;

  /// Номер спроби: скасований і одразу повторений трек не має зачепити попередній запуск.
  int _token = 0;

  bool get isActive => switch (status) {
    DownloadStatus.queued ||
    DownloadStatus.fetching ||
    DownloadStatus.downloading ||
    DownloadStatus.converting ||
    DownloadStatus.importing => true,
    _ => false,
  };

  /// Викликається, коли змінився статус (трек переходить між розділами сторінки).
  VoidCallback? onStatusChanged;

  void _set(void Function() f) {
    final before = status;
    f();
    notifyListeners();
    if (status != before) onStatusChanged?.call();
  }
}

/// Черга завантажень за посиланням через yt-dlp.
class Downloader extends ChangeNotifier {
  Downloader(this.tools, this.importer, this.library, this.settings) {
    // Щоб сторінка завантажень одразу знала, які треки вже студійні.
    _loadAudioOf().then((_) {
      if (!_closed) notifyListeners();
    }, onError: (_) {});
  }
  bool _closed = false;
  int _runs = 0;
  final ToolsManager tools;
  final Importer importer;
  final Library library;
  final Settings settings;

  /// На телефоні кожен yt-dlp — це ще й Python з JavaScript-рушієм; три одразу вішають систему.
  static int get maxParallel => isAndroid ? 2 : 3;
  final List<DownloadJob> jobs = [];

  /// Аналіз посилання (одиночний трек чи плейлист).
  bool analyzing = false;
  String? analyzeError;

  /// Підсумок останнього аналізу посилання (для плейлистів).
  String? analyzeInfo;

  bool get busy => jobs.any((j) => j.isActive);
  int get activeCount => jobs.where((j) => j.isActive).length;

  static final _bareHost = RegExp(
    r'^(?:(?:www|m|music)\.)?(?:youtube\.com|youtu\.be|soundcloud\.com|on\.soundcloud\.com|open\.spotify\.com)/',
    caseSensitive: false,
  );

  /// Посилання з довільного тексту («Послухай https://…», «youtu.be/…», spotify:track:…) або null.
  static String? extractUrl(String? text) {
    final t = text?.trim() ?? '';
    if (t.startsWith('spotify:')) return Spotify.isSpotifyUrl(t) ? t : null;
    if (_bareHost.hasMatch(t)) return 'https://${t.split(RegExp(r'\s')).first}';
    final u = RegExp(r'https?://[^\s<>"«»]+').firstMatch(t)?.group(0);
    return u != null && looksLikeUrl(u) ? u : null;
  }

  static bool looksLikeUrl(String s) {
    final u = Uri.tryParse(s.trim());
    return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.contains('.');
  }

  /// Усі нові завдання додаються через цей метод — щоб сторінка бачила зміни статусів.
  void _addJob(DownloadJob j) {
    j.onStatusChanged = notifyListeners;
    jobs.add(j);
  }

  /// Додає посилання: якщо це плейлист — створює плейлист і по завданню на кожен трек.
  /// [wholePlaylist]: для посилань «трек у плейлисті» (v= і list=) — качати весь плейлист.
  Future<void> addUrl(String url, {DownloadFormat? format, bool? wholePlaylist}) async {
    url = url.trim();
    AppLog.i('download', 'Нове посилання: $url');
    if (!looksLikeUrl(url) && !Spotify.isSpotifyUrl(url)) {
      analyzeError = 'Це не схоже на посилання';
      notifyListeners();
      return;
    }
    final fmt = format ?? settings.downloadFormat;
    if (Spotify.isSpotifyUrl(url)) return _addSpotify(url, fmt);
    // Одне відео одразу ставимо в чергу: назву й обкладинку yt-dlp однаково дістане під час завантаження.
    if (youtubeId(url) != null && !(wholePlaylist ?? !_isSingleVideo(url))) {
      analyzeError = null;
      analyzeInfo = null;
      _addJob(DownloadJob(url: url, format: fmt));
      return _prepareAndPump(fmt);
    }
    analyzing = true;
    analyzeError = null;
    analyzeInfo = null;
    notifyListeners();
    try {
      await _loadAudioOf();
      await tools.ensureYtDlp();
      if (fmt != DownloadFormat.original) await tools.ensureFfmpeg();
      final r = await Tools.runYtDlp([
        '-J',
        '--flat-playlist',
        '--no-warnings',
        // Посилання на конкретне відео (YouTube / YouTube Music з параметром v=) завантажуємо
        // як один трек, навіть якщо в ньому є list= (мікс, радіо, альбом).
        if (wholePlaylist ?? !_isSingleVideo(url)) '--yes-playlist' else '--no-playlist',
        url,
      ]);
      if (r.exitCode != 0) {
        throw Exception(_lastLine(r.stderr as String) ?? 'yt-dlp завершився з помилкою');
      }
      final info = await decodeJsonBg(r.stdout as String) as Map<String, dynamic>;
      if (info['_type'] == 'playlist' && info['entries'] is List) {
        final entries = (info['entries'] as List).whereType<Map<String, dynamic>>().toList();
        final rawName = (info['title'] as String?)?.trim();
        final name = (rawName == null || rawName.isEmpty) ? 'Завантажений плейлист' : rawName;
        final pid = await _playlistFor(name, '${info['id'] ?? url}');
        final order = <int, int>{};
        var already = 0;
        for (final (i, e) in entries.indexed) {
          final u = (e['webpage_url'] ?? e['url']) as String?;
          if (u == null) continue;
          final have = ownedEntry(e, u);
          if (have != null) {
            // Трек уже в бібліотеці — не качаємо вдруге, лише додаємо в плейлист.
            already++;
            order.putIfAbsent(have, () => i);
            continue;
          }
          if (_queuedIn(pid, (j) => sourceKey(j.url) == sourceKey(u) || j.requestedUrl == u, i)) continue;
          _addJob(
            DownloadJob(url: u, format: fmt, title: e['title'] as String?, playlistId: pid)
              ..playlistName = name
              ..order = i
              ..channel = (e['channel'] ?? e['uploader']) as String?
              ..durationSec = (e['duration'] as num?)?.round(),
          );
        }
        await fillPlaylist(pid, order);
        final queued = jobs.where((j) => j.playlistId == pid && j.isActive).length;
        analyzeInfo =
            'Плейлист «$name»: ${tracksCount(entries.length)}'
            '${queued > 0 ? ', у черзі $queued' : ''}'
            '${already > 0 ? ', уже були в бібліотеці: $already' : ''}';
      } else {
        _addJob(
          DownloadJob(url: url, format: fmt, title: info['title'] as String?)
            ..artist = (info['artist'] ?? info['uploader'] ?? info['channel']) as String?
            ..thumbnail = info['thumbnail'] as String?,
        );
      }
    } catch (e) {
      AppLog.e('download', 'Не вдалося розібрати посилання $url: $e');
      analyzeError = _friendlyError(e.toString());
    } finally {
      analyzing = false;
      notifyListeners();
      _pump();
    }
  }

  /// Готуємо інструменти й запускаємо чергу (для завдань, доданих без аналізу посилання).
  Future<void> _prepareAndPump(DownloadFormat fmt) async {
    notifyListeners();
    try {
      await tools.ensureYtDlp();
      if (fmt != DownloadFormat.original) await tools.ensureFfmpeg();
    } catch (e) {
      AppLog.e('download', 'Не вдалося підготувати завантажувач: $e');
      analyzeError = _friendlyError('$e');
      for (final j in jobs.where((j) => j.status == DownloadStatus.queued).toList()) {
        j._set(() {
          j.status = DownloadStatus.failed;
          j.error = analyzeError;
        });
      }
      return;
    }
    _pump();
  }

  /// Трек плейлиста, який уже є в бібліотеці: те саме відео або та сама пісня з іншого джерела
  /// (файл із комп'ютера, Spotify, інше відео).
  int? ownedEntry(Map<String, dynamic> e, String url) {
    if (library.idBySource(url) case final int id) return id;
    // Замість цього кліпу раніше скачали студійний запис.
    if (_audioOf?[youtubeId(url)] case final String audio) {
      if (library.idBySource(audio) case final int id) return id;
    }
    // Без тривалості легко сплутати різні записи з однаковою назвою.
    final sec = (e['duration'] as num?)?.round();
    if (sec == null) return null;
    final d = describe(e, null);
    final title = d.title, artist = d.artist;
    if (title == null || artist == null || artist.isEmpty) return null;
    return library.findSame(title, artist, sec)?.id;
  }

  /// Чи цей трек уже качається в плейлист [pid]. Якщо так — оновлює його місце; невдалі спроби
  /// прибирає, бо їх замінить нове завдання.
  bool _queuedIn(int? pid, bool Function(DownloadJob) same, int order) {
    bool match(DownloadJob j) => j.playlistId == pid && same(j);
    final active = jobs.where((j) => j.isActive && match(j)).firstOrNull;
    if (active != null) {
      active.order = order;
      return true;
    }
    jobs.removeWhere((j) => j.status != DownloadStatus.done && match(j));
    return false;
  }

  /// Чи вже є активне завантаження цього посилання.
  bool _isQueued(String url) {
    final k = sourceKey(url);
    return k != null &&
        jobs.any((j) => j.isActive && (sourceKey(j.url) == k || sourceKey(j.requestedUrl) == k));
  }

  /// Завдання для треку з онлайн-пошуку (для кнопки біля результату).
  DownloadJob? jobFor(String url) {
    final k = sourceKey(url);
    if (k == null) return null;
    for (final j in jobs.reversed) {
      if (sourceKey(j.url) == k || sourceKey(j.requestedUrl) == k) return j;
    }
    return null;
  }

  /// Трек із результатів пошуку: усі дані вже відомі, тож качаємо одразу.
  Future<void> addTrack(OnlineTrack t, {DownloadFormat? format}) => addTracks([t], format: format);

  Future<void> addTracks(List<OnlineTrack> list, {DownloadFormat? format}) async {
    final fmt = format ?? settings.downloadFormat;
    analyzeError = null;
    for (final t in list) {
      if (library.idBySource(t.url) != null || _isQueued(t.url)) continue;
      // Невдалу спробу замінюємо новою, щоб не було двох рядків з одним треком.
      jobs.removeWhere(
        (j) => !j.isActive && j.status != DownloadStatus.done && sourceKey(j.url) == sourceKey(t.url),
      );
      _addJob(
        DownloadJob(
            url: t.url,
            format: fmt,
            title: t.title,
            wanted: WantedTrack(
              title: t.title,
              artist: t.artist,
              album: t.album,
              durationSec: t.durationSec,
              coverUrl: t.source == 'YouTube' ? null : t.thumb,
            ),
          )
          ..artist = t.artist
          ..thumbnail = t.thumb
          ..durationSec = t.durationSec,
      );
    }
    await _prepareAndPump(fmt);
  }

  /// Плейлист із такою назвою (якщо вже завантажували — докачуємо в нього) або новий.
  Map<String, String>? _playlistOf;
  File get _playlistOfFile => File(p.join(AppPaths.root.path, 'playlist_sources.json'));

  /// Плейлист для посилання. Різні плейлисти з однаковою назвою («Greatest Hits») не змішуємо.
  Future<int> _playlistFor(String name, String key) async {
    final of = _playlistOf ??= await _readMap(_playlistOfFile);
    final same = library.playlists.where((p) => of['${p.id}'] == key).firstOrNull;
    if (same != null) return same.id;
    final pid =
        library.playlists
            .where((p) => p.name.toLowerCase() == name.toLowerCase() && of['${p.id}'] == null)
            .firstOrNull
            ?.id ??
        await library.createPlaylist(name);
    of['$pid'] = key;
    unawaited(writeAtomic(_playlistOfFile.path, jsonEncode(of)).catchError((Object _) {}));
    return pid;
  }

  static Future<Map<String, String>> _readMap(File f) async {
    try {
      return (jsonDecode(await f.readAsString()) as Map).cast<String, String>();
    } catch (_) {
      return {}; // Файлу ще немає.
    }
  }

  /// Посилання Spotify: беремо звідти назви, а самі треки шукаємо на YouTube Music.
  Future<void> _addSpotify(String url, DownloadFormat fmt) async {
    analyzing = true;
    analyzeError = null;
    analyzeInfo = null;
    notifyListeners();
    try {
      final item = await Spotify.fetch(url);
      if (item.tracks.isEmpty) {
        throw const FormatException('У цьому посиланні Spotify немає доступних треків');
      }
      int? pid;
      final order = <int, int>{};
      var already = 0;
      if (item.type != 'track') {
        pid = await _playlistFor(
          item.title.isEmpty ? 'Плейлист Spotify' : item.title,
          Spotify.parse(url)?.$2 ?? url,
        );
      }
      for (final (i, t) in item.tracks.indexed) {
        final have = library.findSame(t.title, t.artist, t.durationSec);
        if (have != null) {
          already++;
          order.putIfAbsent(have.id, () => i);
          continue;
        }
        if (_queuedIn(pid, (j) => j.wanted?.title == t.title && j.wanted?.artist == t.artist, i)) continue;
        _addJob(
          DownloadJob(url: '', format: fmt, title: t.title, playlistId: pid, wanted: t)
            ..playlistName = item.title
            ..order = i
            ..artist = t.artist
            ..thumbnail = t.coverUrl
            ..durationSec = t.durationSec,
        );
      }
      if (pid != null) await fillPlaylist(pid, order);
      analyzeInfo = item.type == 'track'
          ? (already > 0 ? '«${item.title}» уже є в бібліотеці' : null)
          : 'Spotify «${item.title}»: ${tracksCount(item.tracks.length)}'
                '${already > 0 ? ', уже були в бібліотеці: $already' : ''}'
                '${item.truncated ? '. Spotify показує лише перші ${Spotify.maxTracks} треків плейлиста' : ''}';
      analyzing = false;
      await _prepareAndPump(fmt);
    } catch (e) {
      AppLog.e('download', 'Spotify $url: $e');
      analyzeError = _friendlyError(e is FormatException ? e.message : '$e');
    } finally {
      analyzing = false;
      notifyListeners();
    }
  }

  void cancel(DownloadJob j) {
    j._token++;
    j._process?.kill();
    j._process = null;
    j._set(() => j.status = DownloadStatus.canceled);
    notifyListeners();
    _pump();
  }

  /// Перед виходом: yt-dlp — окремі процеси, без цього вони качали б далі.
  Future<void> shutdown() async {
    _closed = _stopRestore = true;
    final active = jobs.where((j) => j.isActive).toList();
    for (final j in active) {
      j._token++;
      j.status = DownloadStatus.canceled;
    }
    await Future.wait([for (final j in active) ?j._process?.kill()])
        .timeout(const Duration(seconds: 3), onTimeout: () => const []);
  }

  void retry(DownloadJob j) {
    _fresh(j);
    j._set(() {
      j.status = DownloadStatus.queued;
      j.error = null;
      j.progress = 0;
    });
    _pump();
  }

  void clearFinished() {
    jobs.removeWhere((j) => !j.isActive);
    notifyListeners();
  }

  void _pump() {
    final running = jobs.where(
      (j) =>
          j.status == DownloadStatus.fetching ||
          j.status == DownloadStatus.downloading ||
          j.status == DownloadStatus.converting ||
          j.status == DownloadStatus.importing,
    );
    var free = maxParallel - running.length;
    for (final j in jobs) {
      if (free <= 0) break;
      if (j.status == DownloadStatus.queued) {
        free--;
        _run(j);
      }
    }
    notifyListeners();
  }

  Future<void> _run(DownloadJob j) async {
    // Лише часу замало: дві закачки, що стартують разом, потрапили б в одну папку й переплутали файли.
    final dir = Directory(
      p.join(AppPaths.temp.path, 'dl_${DateTime.now().microsecondsSinceEpoch}_${_runs++}'),
    );
    final token = ++j._token;
    bool stale() => token != j._token;
    j._set(() => j.status = DownloadStatus.fetching);
    var imported = false;
    try {
      await dir.create(recursive: true);
      // Чергу могла запустити інша дія, поки yt-dlp чи ffmpeg ще встановлюються.
      await tools.ensureYtDlp();
      if (j.format != DownloadFormat.original) await tools.ensureFfmpeg();
      if (stale()) return;
      if (j.url.isEmpty) {
        // Трек зі Spotify: знаходимо той самий запис на YouTube Music.
        final w = j.wanted!;
        j._set(() => j.note = 'Шукаю на YouTube Music…');
        final m = await OnlineFinder.match(w);
        if (stale()) return;
        if (m == null) throw Exception('Трек не знайдено на YouTube Music');
        AppLog.i('download', 'Spotify «${w.artist} — ${w.title}» → ${m.artist} — ${m.title} (${m.url})');
        j._set(() {
          j.url = m.url;
          j.note = null;
          j._audioChecked = true;
        });
        if (m.source == 'YouTube Music') await _rememberAudio(m.id, m.url);
      }
      await _preferAudio(j, stale);
      if (stale()) return;
      final pid = j.playlistId;
      if (pid != null || j._clipUrl != null || j.replaces != null) {
        // Поки трек чекав у черзі, він міг з'явитися в бібліотеці — вдруге не качаємо.
        if (library.idBySource(j.url) case final int have) {
          if (pid != null) await _addToPlaylist(pid, have, j.order);
          if (stale()) return;
          final s = library.byId[have];
          final swap = j.replaces;
          if (swap != null && swap != have) unawaited(_swap(swap, have, merge: true));
          j._set(() {
            j.trackId = have;
            j.title = s?.title ?? j.title;
            j.artist = s?.artist ?? j.artist;
            j.progress = 1;
            j.status = DownloadStatus.done;
          });
          return;
        }
      }
      final args = <String>[
        '--no-playlist',
        '--no-warnings',
        // --print вмикає тихий режим, і без --progress відсотки не надходять узагалі.
        '--progress',
        '--newline',
        '--socket-timeout',
        '20',
        '--no-mtime',
        // YouTube інколи віддає 403 на окремі фрагменти — повторюємо самі.
        '--retries',
        '10',
        '--fragment-retries',
        '10',
        '--extractor-retries',
        '3',
        '-f',
        'bestaudio/best',
        '-o',
        p.join(dir.path, 'audio.%(ext)s'),
        '--write-info-json',
        '--write-thumbnail',
        '--progress-template',
        'download:[P]%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s',
        '--print',
        'after_move:[F]%(filepath)s',
        '--print',
        'before_dl:[T]%(track,title)s',
        '--no-simulate',
      ];
      if (tools.hasFfmpeg) args.addAll(['--ffmpeg-location', Tools.ffmpegLocation]);
      switch (j.format) {
        case DownloadFormat.original:
          break;
        case DownloadFormat.mp3:
          args.addAll(['-x', '--audio-format', 'mp3', '--audio-quality', '0']);
        case DownloadFormat.opus:
          args.addAll(['-x', '--audio-format', 'opus']);
        case DownloadFormat.flac:
          args.addAll(['-x', '--audio-format', 'flac']);
      }
      args.add(j.url);

      String? outFile;
      final errLines = <String>[];
      final proc = await Tools.startYtDlp(
        args,
        onStdout: (line) {
          if (stale()) return;
          if (line.startsWith('[P]')) {
            final parts = line.substring(3).split('|');
            final pct = double.tryParse(parts[0].replaceAll('%', '').trim());
            j._set(() {
              j.status = DownloadStatus.downloading;
              if (pct != null) j.progress = pct / 100;
              j.speed = parts.length > 1 ? parts[1].trim() : null;
              j.eta = parts.length > 2 ? parts[2].trim() : null;
            });
          } else if (line.startsWith('[F]')) {
            outFile = line.substring(3).trim();
            AppLog.i('download', 'Файл: $outFile');
          } else if (line.startsWith('[T]')) {
            final t = line.substring(3).trim();
            if (j.title == null && t.isNotEmpty && t != 'NA') j._set(() => j.title = t);
          } else {
            if (line.contains('[ExtractAudio]')) j._set(() => j.status = DownloadStatus.converting);
            AppLog.i('yt-dlp', line);
          }
        },
        onStderr: (l) {
          errLines.add(l);
          AppLog.w('yt-dlp', l);
        },
      );
      // Скасували, поки процес запускався.
      if (stale()) {
        await proc.kill();
        return;
      }
      j._process = proc;
      final code = await proc.exitCode;
      AppLog.i('download', 'yt-dlp завершився з кодом $code: ${j.title ?? j.url}');
      if (stale()) return;
      j._process = null;
      if (code != 0) {
        throw Exception(
          errLines.lastWhere(
            (l) => l.contains('ERROR'),
            orElse: () => errLines.isEmpty ? 'код $code' : errLines.last,
          ),
        );
      }

      // Знаходимо аудіо, info.json і обкладинку в тимчасовій папці.
      final files = await dir.list().where((e) => e is File).cast<File>().toList();
      outFile ??= files.map((f) => f.path).firstWhere((f) => isAudioFile(f), orElse: () => '');
      if (outFile == null || outFile!.isEmpty || !await File(outFile!).exists()) {
        throw Exception('Файл не знайдено після завантаження');
      }
      Map<String, dynamic> info = {};
      final infoFile = files.where((f) => f.path.endsWith('.info.json')).firstOrNull;
      if (infoFile != null) {
        info = await _readInfo(infoFile.path);
      }
      final thumb = files
          .where((f) => const {'.jpg', '.jpeg', '.png', '.webp'}.contains(p.extension(f.path).toLowerCase()))
          .firstOrNull;

      j._set(() => j.status = DownloadStatus.importing);
      final w = j.wanted;
      final vid = youtubeId(j.url) ?? (info['extractor_key'] == 'Youtube' ? info['id'] as String? : null);
      // Мініатюра відео часто дрібна й 16:9 — беремо квадратну обкладинку альбому з YouTube Music.
      final hq =
          await _saveCover(w?.coverUrl, dir.path) ??
          (vid == null ? null : await _saveCover(await YtMusic.coverUrl(vid, wanted: w), dir.path));
      if (w != null && (j.requestedUrl.isEmpty || j.replaced)) {
        // Трек підбирали автоматично — звіряємо, що прийшла саме та версія.
        final sec = (info['duration'] as num?)?.round();
        final wrongLength = sec != null && w.durationSec != null && (sec - w.durationSec!).abs() > 15;
        final name = '${info['title'] ?? ''}';
        if (wrongLength ||
            otherVersion(
              w,
              title: name,
              artist: '${info['artist'] ?? ''} ${w.artist}',
              album: '${info['album'] ?? ''}',
            )) {
          throw Exception('Знайдено іншу версію: «$name»');
        }
      }
      final meta = describe(info, w, fallbackTitle: j.title);
      if (stale()) return;
      final before = library.byId.keys.toSet();
      final id = await importer.importWithOverride(
        outFile!,
        MetadataOverride(
          title: meta.title,
          artist: meta.artist,
          album: meta.album,
          year: w?.year ?? int.tryParse('${info['release_year'] ?? ''}'),
          coverPath: hq ?? thumb?.path,
          source: j.url,
        ),
      );
      if (id == null) throw Exception('Не вдалося імпортувати файл');
      imported = true;
      // Той самий файл уже був у бібліотеці.
      final known = before.contains(id);
      if (stale()) return;
      if (pid != null) await _addToPlaylist(pid, id, j.order);
      final swap = j.replaces;
      if (swap != null && swap != id) unawaited(_swap(swap, id, merge: known));
      if (stale()) return;
      j._set(() {
        j.trackId = swap != null && !known ? swap : id;
        j.title = meta.title ?? j.title;
        j.artist = meta.artist ?? j.artist;
        j.progress = 1;
        j.status = DownloadStatus.done;
      });
    } catch (e, st) {
      if (!stale()) {
        j._process = null;
        final msg = e.toString();
        AppLog.e('download', 'Помилка «${j.title ?? j.url}»: $msg\n$st');
        if (!imported && j._clipUrl != null && !_isBotCheck(msg) && (_isCritical(msg) || j.requeues >= 2)) {
          j.requeues = 0;
          j.url = j._clipUrl!;
          j._clipUrl = null;
          j.note = 'Аудіоверсія недоступна — качаю звук із відео';
          _requeue(j);
        } else if (_isCritical(msg)) {
          // Відео видалене/приватне/заблоковане — пробуємо знайти той самий трек деінде.
          final replacement =
              settings.findReplacements && !j.replaced && j.replaces == null && !_isBotCheck(msg)
              ? await _findReplacement(j)
              : null;
          // Поки шукали, завантаження могли скасувати.
          if (stale()) return;
          if (replacement != null) {
            j.url = replacement;
            j.replaced = true;
            j.note = 'Оригінал недоступний — качаю знайдену заміну';
            _requeue(j);
          } else {
            j._set(() {
              j.status = DownloadStatus.failed;
              j.error = _friendlyError(msg);
            });
          }
        } else if (!imported && j.requeues < 2) {
          // Тимчасова помилка — переносимо трек у кінець черги, спробуємо пізніше.
          j.requeues++;
          j.note = 'Повтор ${j.requeues}/2: ${_friendlyError(msg)}';
          _requeue(j);
        } else {
          j._set(() {
            j.status = DownloadStatus.failed;
            j.error = _friendlyError(msg);
          });
        }
      }
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
      _pump();
    }
  }

  /// Відео → посилання на студійний запис, який ми качаємо замість нього.
  Map<String, String>? _audioOf;
  File get _audioOfFile => File(p.join(AppPaths.root.path, 'audio_versions2.json'));

  Future<Map<String, String>> _loadAudioOf() async {
    if (_audioOf case final known?) return known;
    final known = await _readMap(_audioOfFile);
    if (!_audioOfFile.existsSync()) {
      // До 0.6.3 концерти помилково вважалися кліпами: заміни визначаємо заново.
      final old = await _readMap(File(p.join(AppPaths.root.path, 'audio_versions.json')));
      known.addEntries(old.entries.where((e) => youtubeId(e.value) == e.key));
    }
    return _audioOf ??= known;
  }

  /// Запам'ятовує студійний запис для відео; власне посилання — це вже він і є.
  Future<void> _rememberAudio(String? videoId, String url) async {
    final known = await _loadAudioOf();
    if (videoId == null || known[videoId] == url) return;
    known[videoId] = url;
    unawaited(writeAtomic(_audioOfFile.path, jsonEncode(known)).catchError((Object _) {}));
  }

  // ---------- Відновлення: звук із відео → студійні записи ----------

  /// Чи відкритий файл цього треку плеєром: замінювати його можна лише потім.
  bool Function(int id) inUse = (_) => false;

  bool restoring = false;
  int restoreDone = 0, restoreTotal = 0;
  String? restoreInfo;
  bool _stopRestore = false;
  final _noAudio = <int>{};

  /// Треки, скачані з YouTube, про які не відомо, що це студійний запис.
  List<Song> get clipSongs => [
    for (final s in library.songs)
      if (youtubeId(s.source ?? '') case final String id)
        if (!_noAudio.contains(s.id) && youtubeId(_audioOf?[id] ?? '') != id) s,
  ];

  void stopRestore() => _stopRestore = true;

  /// Знаходить студійні записи для пісень, скачаних із відео, і качає їх на заміну.
  Future<void> restoreAudio() async {
    if (restoring) return;
    restoring = true;
    _stopRestore = false;
    restoreInfo = null;
    await _loadAudioOf();
    final list = clipSongs;
    restoreTotal = list.length;
    restoreDone = 0;
    notifyListeners();
    var found = 0, missing = 0, errors = 0;
    for (final s in list) {
      if (_stopRestore || errors >= 3) break;
      final busyWith = jobs.any((j) => j.isActive && j.replaces == s.id);
      if (!busyWith && library.byId.containsKey(s.id)) {
        try {
          final (:isAudio, :track) = await studioFor(s);
          errors = 0;
          final id = youtubeId(s.source!)!;
          if (isAudio || track?.id == id) {
            await _rememberAudio(id, s.source!);
          } else if (track == null) {
            missing++;
            _noAudio.add(s.id);
            await _officialCover(s, id);
          } else {
            found++;
            await _rememberAudio(id, track.url);
            await _rememberAudio(track.id, track.url);
            _addJob(
              DownloadJob(
                  url: track.url,
                  format: settings.downloadFormat,
                  title: s.title,
                  wanted: WantedTrack(
                    title: s.title,
                    artist: s.artist.isEmpty ? track.artist : s.artist,
                    album: s.album.isEmpty ? track.album : s.album,
                    durationSec: track.durationSec,
                    coverUrl: track.thumb,
                  ),
                )
                ..replaces = s.id
                .._audioChecked = true
                ..artist = s.artist
                ..thumbnail = track.thumb
                ..durationSec = track.durationSec,
            );
            unawaited(_prepareAndPump(settings.downloadFormat));
          }
        } catch (e) {
          errors++;
          AppLog.w('download', 'Не вдалося перевірити «${s.title}»: $e');
        }
      }
      restoreDone++;
      notifyListeners();
    }
    restoring = false;
    restoreInfo = [
      if (errors >= 3) 'YouTube Music не відповідає, перевірку зупинено.',
      if (_stopRestore) 'Перевірку зупинено.',
      found == 0 ? 'Замінювати нічого.' : 'Студійних версій знайдено: $found.',
      if (missing > 0) 'Без надійного збігу: $missing, ці треки лишилися як були.',
    ].join(' ');
    notifyListeners();
  }

  /// Запису немає, але офіційна обкладинка може бути — ставимо її замість кадру з відео.
  Future<void> _officialCover(Song s, String videoId) async {
    if (s.coverFile?.endsWith('_hq.jpg') ?? false) return;
    final url = await YtMusic.coverUrl(
      videoId,
      wanted: WantedTrack(title: s.title, artist: s.artist, album: s.album),
    );
    final file = await _saveCover(url, AppPaths.temp.path);
    if (file == null) return;
    final name = '${s.fileHash}_hq.jpg';
    await File(file).copy(AppPaths.cover(name)!);
    await library.setCover(s.id, name, auto: true);
  }

  /// Студійний запис для треку бібліотеки.
  static Future<({bool isAudio, OnlineTrack? track})> studioFor(Song s) async {
    if (isSpecialVersion(s.title)) return (isAudio: true, track: null);
    final r = await YtMusic.audioFor(youtubeId(s.source!)!);
    if (r.isAudio || s.artist.isEmpty) return (isAudio: r.isAudio, track: r.track);
    final w = WantedTrack(
      title: s.title,
      artist: s.artist,
      album: s.album,
      durationSec: s.durationMs > 0 ? s.durationMs ~/ 1000 : null,
    );
    // Трек підписано як оригінал, а скачалося щось інше (скажімо, гачі-ремікс): віримо підпису.
    final wrong =
        r.clip != null &&
        (isSpecialVersion(r.clip!.title) || otherVersion(w, title: r.clip!.title, artist: r.clip!.artist));
    if (r.track != null && !wrong) return (isAudio: false, track: r.track);
    final songs = await YtMusic.search('${firstArtist(s.artist)} ${s.title}');
    return (isAudio: false, track: YtMusic.pickAudio(w, songs, official: false, anyLength: wrong));
  }

  /// Замінює файл треку [id] файлом [freshId], щойно плеєр його відпустить.
  /// [merge] — студійний запис уже був окремим треком бібліотеки: тоді об'єднуємо їх.
  Future<void> _swap(int id, int freshId, {required bool merge}) async {
    while (inUse(id)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_closed) return;
    }
    try {
      await (merge ? library.mergeDuplicates(freshId, [id]) : library.replaceAudio(id, freshId));
    } catch (e) {
      AppLog.e('download', 'Не вдалося замінити файл треку: $e');
    }
    // Список завантажень показує обкладинку вже заміненого треку.
    if (!_closed) notifyListeners();
  }

  /// Якщо посилання веде на кліп, качаємо саму пісню: без вступів, діалогів і звуків зі сцени.
  Future<void> _preferAudio(DownloadJob j, bool Function() stale) async {
    final id = youtubeId(j.url);
    if (id == null || j._audioChecked) return;
    if (isSpecialVersion(j.wanted?.title ?? j.title ?? '')) return;
    final known = await _loadAudioOf();
    var audio = known[id];
    if (audio == null) {
      for (var attempt = 1; attempt <= 2; attempt++) {
        try {
          final r = await YtMusic.audioFor(id);
          final t = r.track;
          audio = r.isAudio ? j.url : t?.url;
          j._audioChecked = true;
          if (t != null) {
            AppLog.i('download', 'Замість відео $id качаю трек: ${t.artist} — ${t.title} (${t.url})');
          }
          break;
        } catch (e) {
          AppLog.w('download', 'Не вдалося перевірити, чи є аудіоверсія $id: $e');
          if (attempt == 1) await Future<void>.delayed(const Duration(seconds: 2));
        }
        if (stale()) return;
      }
    }
    if (stale()) return;
    if (audio == null) return;
    await _rememberAudio(id, audio);
    if (youtubeId(audio) == id) return;
    await _rememberAudio(youtubeId(audio), audio);
    j._audioChecked = true;
    j._clipUrl = j.url;
    j.url = audio;
  }

  /// Плейлист могли видалити, поки трек качався, — сам трек однаково вже в бібліотеці.
  Future<void> _addToPlaylist(int pid, int trackId, int? at) =>
      _inTurn(() => _addToPlaylistNow(pid, trackId, at));

  /// Зміни плейлистів — по черзі, щоб паралельні завантаження не додали трек двічі.
  Future<void> _turn = Future.value();
  Future<void> _inTurn(Future<void> Function() fn) {
    final f = _turn.then((_) => fn());
    _turn = f.catchError((Object _) {});
    return f;
  }

  Future<void> _addToPlaylistNow(int pid, int trackId, int? at) async {
    try {
      if (!await library.playlistExists(pid)) return;
      final already = (await library.loadEntries(pid)).any((e) => e.trackId == trackId);
      if (!already) await library.addToPlaylist(pid, [trackId]);
      if (at != null) (_order[pid] ??= {}).putIfAbsent(trackId, () => at);
      _scheduleOrder(pid);
    } catch (e) {
      AppLog.w('download', 'Не вдалося додати трек до плейлиста: $e');
    }
  }

  /// Переносить трек у кінець черги завантажень.
  void _requeue(DownloadJob j) {
    jobs.remove(j);
    jobs.add(j);
    j._set(() {
      j.status = DownloadStatus.queued;
      j.progress = 0;
      j.error = null;
    });
    notifyListeners();
  }

  /// Помилки, після яких повторювати те саме посилання немає сенсу.
  /// YouTube обмежив запити з цієї адреси: справа не в треку, тож заміна не допоможе.
  static bool _isBotCheck(String e) => e.contains('not a bot');

  static bool _isCritical(String e) => RegExp(
    r'Video unavailable|Private video|This video (is|has been) (no longer available|removed)|'
    r'not available in your country|blocked it|copyright|Sign in to confirm|members-only|'
    r'Join this channel|Трек не знайдено|Знайдено іншу версію|age-restricted|Unsupported URL|account associated with this video has been terminated',
    caseSensitive: false,
  ).hasMatch(e);

  /// Шукає той самий трек на YouTube за назвою й каналом (з перевіркою тривалості).
  Future<String?> _findReplacement(DownloadJob j) async {
    final w = j.wanted;
    if (w != null && w.artist.isNotEmpty) {
      j._set(() {
        j.status = DownloadStatus.fetching;
        j.note = 'Оригінал недоступний — шукаю заміну…';
      });
      try {
        return (await OnlineFinder.match(w, excludeId: youtubeId(j.url)))?.url;
      } catch (_) {
        return null;
      }
    }
    final title = j.title?.trim() ?? '';
    // У плейлистах недоступні відео часто мають назву на кшталт «[Deleted video]» — шукати нічого.
    if (title.isEmpty || title.startsWith('[') || title.startsWith('http')) return null;
    final channel = (j.channel ?? j.artist ?? '').replaceAll(RegExp(r'\s*-\s*Topic$'), '').trim();
    j._set(() {
      j.status = DownloadStatus.fetching;
      j.note = 'Оригінал недоступний — шукаю заміну…';
    });
    try {
      // «Гурт - Пісня» на каналі лейбла: виконавець — у назві, а не канал.
      final (artist, song) = splitVideoTitle(title);
      final m = await OnlineFinder.match(
        WantedTrack(title: song, artist: artist ?? channel, durationSec: j.durationSec),
        excludeId: youtubeId(j.url),
      );
      return m?.url;
    } catch (_) {}
    return null;
  }

  /// Повторити всі треки з помилками.
  void retryFailed() {
    for (final j in jobs.where((j) => j.status == DownloadStatus.failed).toList()) {
      _fresh(j);
      _requeue(j);
    }
    _pump();
  }

  /// Повтор починаємо з того, що просили, а не з невдалої заміни.
  void _fresh(DownloadJob j) {
    j.requeues = 0;
    j.note = null;
    j.url = j.requestedUrl;
    j.replaced = false;
    j._audioChecked = j.replaces != null;
    j._clipUrl = null;
  }

  void clearDone() {
    jobs.removeWhere((j) => j.status == DownloadStatus.done);
    notifyListeners();
  }

  void clearFailed() {
    jobs.removeWhere((j) => j.status == DownloadStatus.failed || j.status == DownloadStatus.canceled);
    notifyListeners();
  }

  /// Посилання на трек, що відкритий у плейлисті (можна скачати або трек, або весь плейлист).
  static bool hasPlaylistChoice(String url) {
    final list = Uri.tryParse(url.trim())?.queryParameters['list'];
    return (list?.isNotEmpty ?? false) && youtubeId(url.trim()) != null;
  }

  /// Мікси й радіо YouTube (list=RD…) — нескінченні добірки, а не справжні плейлисти.
  static bool isRadioMix(String url) =>
      Uri.tryParse(url.trim())?.queryParameters['list']?.startsWith('RD') ?? false;

  /// Лише потрібні поля з info.json: повний файл — це мегабайти форматів, тож читаємо в ізоляті.
  static Future<Map<String, dynamic>> _readInfo(String path) => Isolate.run(() {
    try {
      final j = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
      const keys = [
        'id', 'extractor_key', 'track', 'title', 'artist', 'creator', 'uploader', 'channel', 'album', //
        'release_year', 'duration',
      ];
      return {for (final k in keys) k: j[k]};
    } catch (_) {
      return <String, dynamic>{};
    }
  });

  static Future<String?> _saveCover(String? url, String dir) async {
    // i.ytimg.com — це кадр із відео, а не обкладинка.
    if (url == null || url.contains('ytimg.com')) return null;
    try {
      final res = await http.get(Uri.parse(YtMusic.hiRes(url))).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || res.bodyBytes.length < 2000) return null;
      final path = p.join(dir, 'pulse_cover.jpg');
      await File(path).writeAsBytes(res.bodyBytes);
      return path;
    } catch (_) {
      return null;
    }
  }

  /// Назва, виконавець і альбом: спершу дані пошуку чи Spotify, потім теги сайту,
  /// і лише тоді — розбір назви відео «Виконавець - Пісня (Official Video)».
  static ({String? title, String? artist, String? album}) describe(
    Map<String, dynamic> info,
    WantedTrack? w, {
    String? fallbackTitle,
  }) {
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    if (w != null && w.artist.isNotEmpty) {
      return (title: w.title, artist: firstArtist(w.artist), album: text(w.album) ?? text(info['album']));
    }
    final channel = text(
      text(info['uploader'] ?? info['channel'])?.replaceAll(RegExp(r'\s*-\s*Topic$|\s*VEVO$'), ''),
    );
    final track = text(info['track']), artist = text(info['artist'] ?? info['creator']);
    if (track != null) {
      return (title: track, artist: firstArtist(artist ?? channel ?? ''), album: text(info['album']));
    }
    final raw = text(info['title']) ?? fallbackTitle;
    if (raw == null) return (title: null, artist: artist ?? channel, album: text(info['album']));
    final (fromTitle, title) = splitVideoTitle(raw);
    return (
      title: title,
      artist: firstArtist(artist ?? fromTitle ?? channel ?? ''),
      album: text(info['album']),
    );
  }

  /// Порядок треків у плейлисті-джерелі: плейлист → (трек → позиція).
  final Map<int, Map<int, int>> _order = {};
  final Map<int, Timer> _orderTimers = {};

  /// Робить плейлист таким, як у джерелі: додає відсутні треки ([order]: трек → позиція)
  /// й розставляє всі. Додане користувачем від себе лишається в кінці.
  Future<void> fillPlaylist(int pid, Map<int, int> order) => _inTurn(() => _fillNow(pid, order));

  Future<void> _fillNow(int pid, Map<int, int> order) async {
    _order[pid] = order;
    final have = {for (final e in await library.loadEntries(pid)) e.trackId};
    final missing = order.keys.where((id) => !have.contains(id)).toList();
    if (missing.isNotEmpty) await library.addToPlaylist(pid, missing);
    await _restoreOrder(pid);
  }

  /// Кілька треків часто завершуються майже одночасно — впорядковуємо один раз на всіх.
  void _scheduleOrder(int pid) {
    _orderTimers[pid]?.cancel();
    _orderTimers[pid] = Timer(const Duration(milliseconds: 700), () => _restoreOrder(pid));
  }

  /// Треки докачуються паралельно — розставляємо їх у плейлисті як в оригіналі.
  Future<void> _restoreOrder(int pid) async {
    final order = _order[pid];
    if (order == null) return;
    // Читаємо з бази напряму: потік бібліотеки оновлюється із затримкою.
    final entries = await library.loadEntries(pid);
    int pos(PlaylistEntry e) => order[e.trackId] ?? 1 << 30;
    final sorted = [...entries]
      ..sort((a, b) {
        final d = pos(a).compareTo(pos(b));
        return d != 0 ? d : a.position.compareTo(b.position);
      });
    for (var i = 0; i < sorted.length; i++) {
      if (sorted[i].id != entries[i].id) return library.setPlaylistOrder(pid, sorted);
    }
  }

  /// Скасувати всі активні завантаження плейлиста.
  void cancelPlaylist(int playlistId) {
    for (final j in jobs.where((j) => j.playlistId == playlistId && j.isActive).toList()) {
      j._token++;
      j._process?.kill();
      j._process = null;
      j._set(() => j.status = DownloadStatus.canceled);
    }
    notifyListeners();
    _pump();
  }

  static bool _isSingleVideo(String url) => youtubeId(url) != null;

  static String? _lastLine(String s) {
    final lines = s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    return lines.isEmpty ? null : lines.last;
  }

  static String _friendlyError(String e) {
    var s = e.replaceFirst('Exception: ', '').replaceFirst(RegExp(r'^ERROR:\s*'), '');
    if (s.contains('Unsupported URL')) return 'Цей сайт не підтримується';
    if (s.contains('Private video')) return 'Приватне відео';
    if (s.contains('Video unavailable') || s.contains('no longer available')) {
      return 'Відео недоступне (видалене або заблоковане в регіоні)';
    }
    if (s.contains('HTTP Error 403')) return 'YouTube тимчасово відхилив запит (403)';
    if (_isBotCheck(s)) return 'YouTube тимчасово обмежив запити. Спробуйте трохи пізніше';
    if (s.contains('Sign in to confirm')) return 'Сайт вимагає входу в акаунт';
    if (s.contains('getaddrinfo') || s.contains('SocketException')) {
      return 'Немає з\'єднання з інтернетом';
    }
    if (s.length > 200) s = '${s.substring(0, 200)}…';
    return s;
  }
}
