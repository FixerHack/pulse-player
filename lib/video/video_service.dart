import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../audio/player_engine.dart';
import '../core/atomic_file.dart';
import '../core/log.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/proc.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../download/tools.dart';
import '../online/match.dart';
import '../online/ytmusic.dart';
import 'video_frames.dart';
import 'video_sync.dart';

enum VideoStatus { off, loading, none, failed, ready }

/// Відео до треку, що грає.
///
/// Звук і далі йде з файлу бібліотеки через [PlayerEngine] (без пауз між треками, з еквалайзером),
/// а кліп відтворює окремий беззвучний плеєр, який підлаштовується під позицію звуку.
/// Працює лише тоді, коли відео справді видно на екрані.
class VideoService extends ChangeNotifier with WidgetsBindingObserver {
  VideoService(this.player, this.settings, this.tools) {
    player.addListener(_onPlayer);
    settings.addListener(_onSettings);
    WidgetsBinding.instance.addObserver(this);
  }

  final PlayerEngine player;
  final Settings settings;
  final ToolsManager tools;

  VideoStatus status = VideoStatus.off;

  /// Чому відео немає ([VideoStatus.none] і [VideoStatus.failed]) — словами для людини.
  String? reason;

  /// Є лише поки відео показується.
  VideoController? controller;
  mk.Player? _video;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _timer;

  int _viewers = 0;
  bool _hidden = false;
  int? _songId;
  int _token = 0;
  bool? _playing;
  double _rate = 1;
  DateTime _soughtAt = DateTime(0);

  /// Прямі посилання живуть кілька годин.
  /// Пошук посилання, що триває: після зміни треку він зайвий, а yt-dlp на телефоні важкий.
  BgProcess? _lookup;
  final _streams = <String, (DateTime, String, Map<String, String>)>{};

  bool get enabled => settings.showVideo;
  void toggle() => settings.update((s) => s.showVideo = !s.showVideo);

  /// Екран плеєра відкрився / закрився.
  void attach() {
    _viewers++;
    scheduleMicrotask(_update);
  }

  void detach() {
    _viewers--;
    scheduleMicrotask(_update);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hidden = state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (hidden == _hidden) return;
    _hidden = hidden;
    _update();
  }

  bool? _lastEnabled;
  void _onSettings() {
    if (_lastEnabled == enabled) return;
    _lastEnabled = enabled;
    _update();
    notifyListeners();
  }

  void _onPlayer() {
    if (player.current?.id != _songId) _update();
    _mirrorPlaying();
  }

  void _set(VideoStatus s) {
    if (status == s) return;
    status = s;
    notifyListeners();
  }

  Future<void> _update() async {
    final song = player.current;
    final want = enabled && !_hidden && _viewers > 0 && song != null;
    if (want && song.id == _songId && status != VideoStatus.off) return;
    final token = ++_token;
    _songId = want ? song.id : null;
    _killLookup();
    await _release();
    if (token != _token) return;
    if (!want) return _set(VideoStatus.off);
    reason = null;
    _set(VideoStatus.loading);
    // Користувач може швидко гортати треки — не шукаємо кліп до кожного.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (token != _token) return;
    // Сервіс чи мережа часом не відповідають з першого разу — пробуємо ще раз самі.
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final id = await _findVideo(song);
        if (token != _token) return;
        if (id == null) return _set(VideoStatus.none);
        return await _open(id, token);
      } catch (e) {
        if (token != _token) return;
        AppLog.w('video', 'Відео для «${song.title}» (спроба $attempt): $e');
        await _release();
        reason = explain(e);
        if (attempt == 1) await Future<void>.delayed(const Duration(seconds: 2));
        if (token != _token) return;
      }
    }
    _set(VideoStatus.failed);
  }

  void _killLookup() {
    _lookup?.kill();
    _lookup = null;
  }

  /// Перед закриттям вікна: текстуру відео треба звільнити, поки вона ще існує.
  Future<void> shutdown() async {
    _token++;
    _killLookup();
    await _release();
    _set(VideoStatus.off);
  }

  void retry() {
    _songId = null;
    _streams.clear();
    _candidates.clear();
    _update();
  }

  /// Чекає, доки стане ясно, чи є відео.
  Future<VideoStatus> settled() async {
    // Екран міг ще не встигнути запустити пошук.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    while (enabled && status == VideoStatus.loading) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return status;
  }

  /// Помилка yt-dlp чи мережі — зрозумілими словами.
  static String explain(Object e) {
    final s = '$e';
    bool has(String re) => RegExp(re, caseSensitive: false).hasMatch(s);
    if (has('not a bot|HTTP Error 429|Too Many Requests')) {
      return 'YouTube тимчасово обмежив запити з вашої мережі. Спробуйте пізніше';
    }
    if (has('confirm your age|age-restricted')) {
      return 'Відео має вікове обмеження, без входу його не показати';
    }
    if (has('in your country|blocked it')) return 'Відео недоступне у вашій країні';
    if (has('Video unavailable|Private video|removed|terminated|members-only|Join this channel')) {
      return 'Відео видалене або приватне';
    }
    if (has(
      'SocketException|ClientException|TimeoutException|Failed host|getaddrinfo|timed out|HandshakeException|не відповів',
    )) {
      return "Немає зв'язку з YouTube. Перевірте інтернет";
    }
    if (has('Failed to open')) return 'YouTube не віддав відео. Спробуйте ще раз або виберіть інше';
    if (has('--vo|the VO|codec')) return 'Пристрій не зміг показати це відео';
    return 'Відео не завантажилося';
  }

  // ---------- Пошук ----------

  Map<String, List<Object?>>? _known;
  File get _knownFile => File(p.join(AppPaths.root.path, 'videos.json'));

  /// «v2» — раніше сюди потрапляли й ролики зі статичною картинкою.
  static String _keyOf(Song s) => 'v2|${s.fileHash}|${s.artist}|${s.title}';

  final _candidates = <String, (List<VideoCandidate>, String?)>{};

  /// До п'яти відео до треку й пояснення, якщо офіційного серед них немає.
  Future<(List<VideoCandidate>, String?)> candidates(Song s) async {
    final key = _keyOf(s);
    final have = _candidates[key];
    if (have != null) return have;
    final all = await YtMusic.videosFor(
      WantedTrack(
        title: s.title,
        artist: s.artist,
        durationSec: s.durationMs > 0 ? s.durationMs ~/ 1000 : null,
      ),
    );
    // Картинку з еквалайзером видно за кадрами: вони майже однакові.
    final motion = await Future.wait([for (final v in all.take(15)) motionOf(v.id)]);
    final moving = [
      for (final (i, v) in all.take(15).indexed)
        if ((motion[i] ?? minMotion) >= minMotion) v,
    ].take(5).toList();
    return _candidates[key] = (moving, whyNone(found: all.length, moving: moving));
  }

  static String? whyNone({required int found, required List<VideoCandidate> moving}) {
    if (found == 0) return 'На YouTube немає відео до цієї пісні';
    if (moving.isEmpty) return 'Знайшлися лише ролики зі статичною картинкою';
    if (!moving.any((v) => v.official)) return 'Офіційного кліпу немає, але можна вибрати аматорське відео';
    return null;
  }

  /// Вибір користувача: [id] відео або null — для цього треку лише обкладинка.
  Future<void> choose(Song s, String? id) async {
    await _loadKnown();
    _known![_keyOf(s)] = [id, DateTime.now().millisecondsSinceEpoch, true];
    _saveKnown();
    if (id != null && !enabled) settings.update((x) => x.showVideo = true);
    _songId = null;
    await _update();
  }

  void _saveKnown() => unawaited(writeAtomic(_knownFile.path, jsonEncode(_known)).catchError((Object _) {}));

  /// Посилання на маленькі версії відео для попереднього перегляду — одним запуском yt-dlp.
  Future<BgProcess> previews(
    List<String> ids, {
    required void Function(String id, String url, Map<String, String> headers) onReady,
    required void Function(String error) onError,
  }) async {
    await tools.ensureYtDlp();
    return Tools.startYtDlp(
      [
        '--no-playlist',
        '--no-warnings',
        '--ignore-errors',
        '--socket-timeout',
        '20',
        '-f',
        'bv[height<=240][vcodec^=avc1][protocol=https]/bv[height<=360][protocol=https]/b[height<=360]/bv',
        '--print',
        '%(.{id,url,http_headers})j',
        for (final id in ids) 'https://www.youtube.com/watch?v=$id',
      ],
      onStdout: (l) {
        if (!l.startsWith('{')) return;
        final j = jsonDecode(l) as Map<String, dynamic>;
        onReady(
          '${j['id']}',
          '${j['url']}',
          (j['http_headers'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v')),
        );
      },
      onStderr: (l) {
        if (l.contains('ERROR')) onError(explain(l));
      },
    );
  }

  Future<Map<String, List<Object?>>> _loadKnown() async {
    return _known ??= await () async {
      try {
        final j = jsonDecode(await _knownFile.readAsString()) as Map<String, dynamic>;
        return j.map((k, v) => MapEntry(k, v as List<Object?>));
      } catch (_) {
        return <String, List<Object?>>{};
      }
    }();
  }

  Future<String?> _findVideo(Song s) async {
    final known = await _loadKnown();
    final now = DateTime.now().millisecondsSinceEpoch;
    // Назву могли виправити — тоді шукаємо знову.
    final key = _keyOf(s);
    final have = known[key];
    if (have != null) {
      final id = have[0] as String?;
      if (id != null) return id;
      if (have.length > 2) {
        reason = 'Для цього треку ви вибрали обкладинку';
        return null;
      }
      // Пошук міг просто не показати кліп — «немає» перевіряємо ще раз наступного дня.
      if (now - (have[1]! as int) < const Duration(days: 1).inMilliseconds && have.length == 2) {
        reason = _candidates[key]?.$2;
        if (reason != null) return null;
      }
    }
    final (list, why) = await candidates(s);
    // Саме вмикаємо лише офіційний кліп; аматорські відео — тільки на вибір людини.
    final id = list.where((v) => v.official).firstOrNull?.id;
    reason = why;
    known[key] = [id, now];
    _saveKnown();
    return id;
  }

  Future<(String, Map<String, String>)> _stream(String id, int token) async {
    final have = _streams[id];
    if (have != null && DateTime.now().difference(have.$1).inHours < 4) return (have.$2, have.$3);
    await tools.ensureYtDlp();
    if (token != _token) throw StateError('скасовано');
    final h = isAndroid ? 480 : 720;
    final out = <String>[], err = <String>[];
    final proc = await Tools.startYtDlp(
      [
        '--no-playlist',
        '--no-warnings',
        '--socket-timeout',
        '20',
        '-f',
        // H.264 декодує апаратно будь-який телефон.
        'bv[height<=$h][vcodec^=avc1][protocol=https]/bv[height<=$h]/b[height<=$h]/b',
        '--print',
        '%(.{url,http_headers})j',
        'https://www.youtube.com/watch?v=$id',
      ],
      onStdout: out.add,
      onStderr: err.add,
    );
    if (token != _token) {
      proc.kill();
      throw StateError('скасовано');
    }
    _lookup = proc;
    final code = await proc.exitCode.timeout(
      // Перший розбір програвача YouTube на телефоні буває довгим.
      Duration(seconds: isAndroid ? 150 : 60),
      onTimeout: () {
        proc.kill();
        return -1;
      },
    );
    if (_lookup == proc) _lookup = null;
    if (code != 0 || out.isEmpty) throw Exception(err.lastOrNull ?? 'yt-dlp не відповів');
    final j = jsonDecode(out.last) as Map<String, dynamic>;
    final url = j['url'] as String;
    final headers = (j['http_headers'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    _streams[id] = (DateTime.now(), url, headers);
    return (url, headers);
  }

  // ---------- Відтворення ----------

  Future<void> _open(String id, int token) async {
    final (url, headers) = await _stream(id, token);
    if (token != _token) return;
    final v = mk.Player(
      configuration: const mk.PlayerConfiguration(title: 'Pulse video', bufferSize: 24 * 1024 * 1024),
    );
    _video = v;
    final c = controller = VideoController(
      v,
      // На телефоні кадри йдуть з апаратного декодера просто на екран: без OpenGL-контексту mpv,
      // який створюється не на кожному пристрої, і з меншою витратою батареї.
      configuration: isAndroid
          ? const VideoControllerConfiguration(vo: 'mediacodec_embed', hwdec: 'mediacodec')
          : const VideoControllerConfiguration(),
    );
    _playing = null;
    _rate = 1;
    mk.Media media() => mk.Media(url, httpHeaders: headers, start: player.position);
    final refused = Completer<void>();
    refused.future.ignore();
    var opened = 0;
    _subs.add(
      v.stream.error.listen((e) {
        AppLog.w('video', e);
        // Під час показу зупиняє лише відмова виводу — інакше замість кліпу був би чорний екран.
        final noOutput = e.contains('(--vo)') || e.contains('the VO') || e.contains('Could not open codec');
        if (token != _token || (status == VideoStatus.ready && !noOutput)) return;
        if (status != VideoStatus.ready) {
          if (e.contains('Failed to open') && ++opened <= 3) {
            // Свіже посилання YouTube інколи запрацьовує лише за кілька секунд.
            Future<void>.delayed(Duration(seconds: 2 * opened), () {
              if (token == _token && _video == v) v.open(media(), play: true);
            });
          } else if (!refused.isCompleted) {
            // Далі [_update] спробує з новим посиланням.
            _streams.remove(id);
            refused.completeError(Exception(e));
          }
          return;
        }
        _streams.remove(id);
        _token++;
        _release();
        reason = explain(e);
        _set(VideoStatus.failed);
      }),
    );
    await v.setVolume(0);
    await v.open(media(), play: true);
    await v.setAudioTrack(mk.AudioTrack.no());
    // Обкладинку прибираємо лише коли є що показати.
    await Future.any([c.waitUntilFirstFrameRendered, refused.future]).timeout(const Duration(seconds: 45));
    if (token != _token) return;
    _soughtAt = DateTime(0);
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _sync());
    _mirrorPlaying();
    _sync();
    _set(VideoStatus.ready);
  }

  void _mirrorPlaying() {
    final v = _video;
    if (v == null || _timer == null || _playing == player.playing) return;
    _playing = player.playing;
    player.playing ? v.play() : v.pause();
  }

  void _sync() {
    final v = _video;
    if (v == null) return;
    final audio = player.position, end = v.state.duration;
    // Кліп коротший за трек — лишаємо останній кадр.
    if (end > Duration.zero && audio >= end - const Duration(milliseconds: 500)) return;
    switch (syncAction(audio - v.state.position, settings.speed)) {
      case SeekVideo():
        // На повільній мережі перемотування щосекунди не дало б відео завантажитися.
        final now = DateTime.now();
        if (now.difference(_soughtAt).inSeconds < 4) return;
        _soughtAt = now;
        _seek(v, audio);
      case SetVideoRate(:final rate):
        if ((rate - _rate).abs() < 0.02) return;
        _rate = rate;
        v.setRate(rate);
    }
  }

  /// Дійшовши до кінця, mpv сам стає на паузу — після перемотування запускаємо знову.
  Future<void> _seek(mk.Player v, Duration to) async {
    await v.seek(to);
    if (_video == v && player.playing) await v.play();
  }

  Future<void> _release() async {
    _timer?.cancel();
    _timer = null;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final v = _video;
    _video = null;
    if (v == null) return;
    controller = null;
    if (status == VideoStatus.ready) _set(VideoStatus.loading);
    // Спершу віджет Video має зникнути з екрана, і лише тоді можна звільняти текстуру.
    await WidgetsBinding.instance.endOfFrame.timeout(const Duration(milliseconds: 300), onTimeout: () {});
    unawaited(v.dispose());
  }
}
