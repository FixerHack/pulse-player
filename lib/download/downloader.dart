import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/log.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import '../import/importer.dart';
import '../online/ytmusic.dart';
import 'tools.dart';

enum DownloadStatus { queued, fetching, downloading, converting, importing, done, failed, canceled }

class DownloadJob extends ChangeNotifier {
  DownloadJob({required this.url, required this.format, this.title, this.playlistId});

  /// Може замінитися на знайдену альтернативу, якщо оригінал недоступний.
  String url;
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
  String? note;
  Process? _process;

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
  Downloader(this.tools, this.importer, this.library, this.settings);
  final ToolsManager tools;
  final Importer importer;
  final Library library;
  final Settings settings;

  static const maxParallel = 3;
  final List<DownloadJob> jobs = [];

  /// Аналіз посилання (одиночний трек чи плейлист).
  bool analyzing = false;
  String? analyzeError;

  /// Підсумок останнього аналізу посилання (для плейлистів).
  String? analyzeInfo;

  int get activeCount => jobs.where((j) => j.isActive).length;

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
    if (!looksLikeUrl(url)) {
      analyzeError = 'Це не схоже на посилання';
      notifyListeners();
      return;
    }
    final fmt = format ?? settings.downloadFormat;
    analyzing = true;
    analyzeError = null;
    analyzeInfo = null;
    notifyListeners();
    try {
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
      final info = jsonDecode(r.stdout as String) as Map<String, dynamic>;
      if (info['_type'] == 'playlist' && info['entries'] is List) {
        final entries = (info['entries'] as List).whereType<Map<String, dynamic>>().toList();
        final rawName = (info['title'] as String?)?.trim();
        final name = (rawName == null || rawName.isEmpty) ? 'Завантажений плейлист' : rawName;
        // Той самий плейлист уже завантажували — докачуємо в нього лише нове.
        final existing = library.playlists
            .where((p) => p.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
        final pid = existing?.id ?? await library.createPlaylist(name);
        final inPlaylist = {for (final e in library.entries[pid] ?? const <PlaylistEntry>[]) e.trackId};
        final byVideo = <String, int>{
          for (final s in library.songs)
            if (s.source != null && _videoId(s.source!) != null) _videoId(s.source!)!: s.id,
        };
        var already = 0;
        final toAdd = <int>[];
        for (final e in entries) {
          final u = (e['url'] ?? e['webpage_url']) as String?;
          if (u == null) continue;
          final vid = _videoId(u) ?? (e['id'] as String?);
          final have = vid == null ? null : byVideo[vid];
          if (have != null) {
            // Трек уже в бібліотеці — не качаємо вдруге, лише додаємо в плейлист.
            already++;
            if (!inPlaylist.contains(have)) toAdd.add(have);
            continue;
          }
          _addJob(
            DownloadJob(url: u, format: fmt, title: e['title'] as String?, playlistId: pid)
              ..playlistName = name
              ..channel = (e['channel'] ?? e['uploader']) as String?
              ..durationSec = (e['duration'] as num?)?.round(),
          );
        }
        _order[pid] = {
          for (var i = 0; i < entries.length; i++)
            if ((_videoId((entries[i]['url'] ?? '') as String) ?? entries[i]['id']) case final String v) v: i,
        };
        if (toAdd.isNotEmpty) await library.addToPlaylist(pid, toAdd);
        await _restoreOrder(pid);
        final queued = jobs.where((j) => j.playlistId == pid && j.isActive).length;
        analyzeInfo =
            'Плейлист «$name»: ${entries.length} треків'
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

  void cancel(DownloadJob j) {
    j._process?.kill();
    j._set(() => j.status = DownloadStatus.canceled);
    notifyListeners();
    _pump();
  }

  void retry(DownloadJob j) {
    j.requeues = 0;
    j.note = null;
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
    final dir = Directory(p.join(AppPaths.temp.path, 'dl_${DateTime.now().microsecondsSinceEpoch}'));
    j._set(() => j.status = DownloadStatus.fetching);
    try {
      await dir.create(recursive: true);
      final args = <String>[
        '--no-playlist',
        '--no-warnings',
        '--newline',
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

      final proc = await Tools.startYtDlp(args);
      j._process = proc;
      String? outFile;
      final errLines = <String>[];
      // forEach (а не listen+asFuture): future завершиться, навіть якщо потік закрився раніше.
      final outDone = proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach((line) {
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
            } else {
              if (line.contains('[ExtractAudio]')) j._set(() => j.status = DownloadStatus.converting);
              AppLog.i('yt-dlp', line);
            }
          });
      final errDone = proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach((l) {
            errLines.add(l);
            AppLog.w('yt-dlp', l);
          });
      final code = await proc.exitCode;
      AppLog.i('download', 'yt-dlp завершився з кодом $code: ${j.title ?? j.url}');
      await outDone.catchError((_) {});
      await errDone.catchError((_) {});
      j._process = null;
      if (j.status == DownloadStatus.canceled) return;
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
        info = jsonDecode(await infoFile.readAsString()) as Map<String, dynamic>;
      }
      final thumb = files
          .where((f) => const {'.jpg', '.jpeg', '.png', '.webp'}.contains(p.extension(f.path).toLowerCase()))
          .firstOrNull;

      j._set(() => j.status = DownloadStatus.importing);
      // Мініатюра відео часто дрібна й 16:9 — беремо квадратну обкладинку альбому з YouTube Music.
      final vid = _videoId(j.url) ?? (info['extractor_key'] == 'Youtube' ? info['id'] as String? : null);
      final hq = vid == null ? null : await YtMusic.downloadCover(vid);
      final title = (info['track'] ?? info['title'] ?? j.title) as String?;
      final artist = (info['artist'] ?? info['creator'] ?? info['uploader'] ?? info['channel']) as String?;
      final id = await importer.importWithOverride(
        outFile!,
        MetadataOverride(
          title: title,
          artist: _firstArtist(artist),
          album: info['album'] as String?,
          year: int.tryParse('${info['release_year'] ?? ''}'),
          coverPath: hq ?? thumb?.path,
          source: j.url,
        ),
      );
      if (id == null) throw Exception('Не вдалося імпортувати файл');
      final pid = j.playlistId;
      if (pid != null) {
        final already = (await library.loadEntries(pid)).any((e) => e.trackId == id);
        if (!already) await library.addToPlaylist(pid, [id]);
        await _restoreOrder(pid);
      }
      j._set(() {
        j.trackId = id;
        j.title = title ?? j.title;
        j.artist = artist;
        j.progress = 1;
        j.status = DownloadStatus.done;
      });
    } catch (e, st) {
      if (j.status != DownloadStatus.canceled) {
        final msg = e.toString();
        AppLog.e('download', 'Помилка «${j.title ?? j.url}»: $msg\n$st');
        if (_isCritical(msg)) {
          // Відео видалене/приватне/заблоковане — пробуємо знайти той самий трек деінде.
          final replacement = settings.findReplacements && !j.replaced ? await _findReplacement(j) : null;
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
        } else if (j.requeues < 2) {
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
  static bool _isCritical(String e) => RegExp(
    r'Video unavailable|Private video|This video (is|has been) (no longer available|removed)|'
    r'not available in your country|blocked it|copyright|Sign in to confirm|members-only|'
    r'Join this channel|age-restricted|Unsupported URL|account associated with this video has been terminated',
    caseSensitive: false,
  ).hasMatch(e);

  /// Шукає той самий трек на YouTube за назвою й каналом (з перевіркою тривалості).
  Future<String?> _findReplacement(DownloadJob j) async {
    final title = j.title?.trim() ?? '';
    // У плейлистах недоступні відео часто мають назву на кшталт «[Deleted video]» — шукати нічого.
    if (title.isEmpty || title.startsWith('[') || title.startsWith('http')) return null;
    final channel = (j.channel ?? '').replaceAll(RegExp(r'\s*-\s*Topic$'), '').trim();
    final query = channel.isEmpty || title.toLowerCase().contains(channel.toLowerCase())
        ? title
        : '$channel $title';
    j._set(() {
      j.status = DownloadStatus.fetching;
      j.note = 'Оригінал недоступний — шукаю заміну…';
    });
    try {
      final r = await Tools.runYtDlp(['-J', '--flat-playlist', '--no-warnings', 'ytsearch6:$query'])
          .timeout(const Duration(seconds: 40));
      if (r.exitCode != 0) return null;
      final entries = ((jsonDecode(r.stdout as String) as Map)['entries'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final failedId = _videoId(j.url);
      final words = _words(title);
      for (final e in entries) {
        final url = (e['url'] ?? e['webpage_url']) as String?;
        if (url == null || _videoId(url) == failedId) continue;
        final d = (e['duration'] as num?)?.round();
        if (j.durationSec != null && d != null && (d - j.durationSec!).abs() > 8) continue;
        // Назва знайденого відео має містити більшість слів з оригінальної назви.
        final found = _words('${e['title'] ?? ''}');
        final overlap = words.where(found.contains).length;
        if (words.isNotEmpty && overlap < (words.length * 0.6).ceil()) continue;
        return url;
      }
    } catch (_) {}
    return null;
  }

  static Set<String> _words(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.length > 1)
      .toSet();

  /// Повторити всі треки з помилками.
  void retryFailed() {
    for (final j in jobs.where((j) => j.status == DownloadStatus.failed).toList()) {
      j.requeues = 0;
      j.note = null;
      _requeue(j);
    }
    _pump();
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
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.host.contains('youtube.com')) return false;
    return (u.queryParameters['v']?.isNotEmpty ?? false) && (u.queryParameters['list']?.isNotEmpty ?? false);
  }

  /// Мікси й радіо YouTube (list=RD…) — нескінченні добірки, а не справжні плейлисти.
  static bool isRadioMix(String url) =>
      Uri.tryParse(url.trim())?.queryParameters['list']?.startsWith('RD') ?? false;

  /// Ідентифікатор відео YouTube з посилання (watch?v=, youtu.be/, shorts/).
  static String? videoIdOf(String url) => _videoId(url);

  static String? _videoId(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return null;
    if (u.host.contains('youtu.be')) return u.pathSegments.firstOrNull;
    if (!u.host.contains('youtube.com')) return null;
    final v = u.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    if (u.pathSegments.length >= 2 && u.pathSegments.first == 'shorts') return u.pathSegments[1];
    return null;
  }

  /// Порядок треків у плейлисті-джерелі: id відео → позиція.
  final Map<int, Map<String, int>> _order = {};

  /// Треки докачуються паралельно — розставляємо їх у плейлисті як в оригіналі.
  Future<void> _restoreOrder(int pid) async {
    final order = _order[pid];
    if (order == null) return;
    // Читаємо з бази напряму: потік бібліотеки оновлюється із затримкою.
    final entries = await library.loadEntries(pid);
    if (entries.length < 2) return;
    final sources = await library.sourcesFor(entries.map((e) => e.trackId).toList());
    int pos(PlaylistEntry e) {
      final src = sources[e.trackId];
      final v = src == null ? null : _videoId(src);
      return v == null ? 1 << 30 : (order[v] ?? 1 << 30);
    }

    final sorted = [...entries]
      ..sort((a, b) {
        final d = pos(a).compareTo(pos(b));
        return d != 0 ? d : a.position.compareTo(b.position);
      });
    if (List.generate(sorted.length, (i) => sorted[i].id).join(',') == entries.map((e) => e.id).join(',')) {
      return;
    }
    await library.setPlaylistOrder(pid, sorted.map((e) => e.id).toList());
  }

  /// Скасувати всі активні завантаження плейлиста.
  void cancelPlaylist(int playlistId) {
    for (final j in jobs.where((j) => j.playlistId == playlistId && j.isActive).toList()) {
      j._process?.kill();
      j._set(() => j.status = DownloadStatus.canceled);
    }
    notifyListeners();
    _pump();
  }

  static bool _isSingleVideo(String url) {
    final u = Uri.tryParse(url);
    return u != null && u.host.contains('youtube.com') && (u.queryParameters['v']?.isNotEmpty ?? false);
  }

  static String? _firstArtist(String? a) => a?.split(RegExp(r',\s*')).first;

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
    if (s.contains('Sign in to confirm')) return 'Сайт вимагає входу в акаунт';
    if (s.contains('getaddrinfo') || s.contains('SocketException')) {
      return 'Немає з\'єднання з інтернетом';
    }
    if (s.length > 200) s = '${s.substring(0, 200)}…';
    return s;
  }
}
