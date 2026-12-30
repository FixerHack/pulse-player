import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../core/atomic_file.dart';
import '../core/paths.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import 'volume.dart';

enum LoopMode { off, all, one }

/// Плеєр + черга.
///
/// Наша черга — джерело правди. У mpv тримаємо лише [поточний, наступний],
/// щоб mpv заздалегідь підвантажував наступний трек і переходив без паузи (gapless).
class PlayerEngine extends ChangeNotifier {
  PlayerEngine(this.library, this.settings);
  final Library library;
  final Settings settings;

  final mk.Player _p = mk.Player(
    configuration: const mk.PlayerConfiguration(title: 'Pulse', logLevel: mk.MPVLogLevel.warn),
  );

  /// Порядок відтворення (id треків).
  List<int> queue = [];

  /// Початковий порядок до перемішування — щоб повернути його, коли shuffle вимкнуть.
  List<int>? _unshuffled;
  int index = -1;
  bool shuffle = false;
  LoopMode repeat = LoopMode.off;

  bool playing = false;
  bool buffering = false;
  bool _ended = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// Гучність 0..1 (положення повзунка). Криву й перерахунок для mpv див. у volume.dart.
  double volume = 0.7;
  bool muted = false;

  /// Що зараз лежить у плейлисті mpv: [поточний, наступний?].
  final List<int> _mpv = [];
  Future<void> _lock = Future.value();
  bool _counted = false;
  Song? _lastCurrent;
  Timer? _saveTimer;

  /// Позиція змінюється часто — окремий потік, щоб не перебудовувати весь UI.
  final positionNotifier = ValueNotifier<Duration>(Duration.zero);

  @override
  void notifyListeners() {
    _lastCurrent = current;
    super.notifyListeners();
  }

  Song? get current => (index >= 0 && index < queue.length) ? library.byId[queue[index]] : null;

  List<Song> get upNext => [
    for (var i = index + 1; i < queue.length; i++)
      if (library.byId[queue[i]] != null) library.byId[queue[i]]!,
  ];

  bool get hasNext => _nextIndex() != null;
  bool get hasPrevious => index > 0 || repeat == LoopMode.all || position.inSeconds > 3;

  Future<void> init() async {
    // Дозволяємо невелике підсилення понад 100% (для вирівнювання тихих треків).
    await _native.setProperty('volume-max', mpvVolumeMax.toStringAsFixed(0));
    // libmpv тепер з підтримкою відео — вбудовані в файли обкладинки декодувати не треба.
    await _native.setProperty('vid', 'no');
    // Більший запас готового звуку: короткі сплески навантаження (завантаження, аналіз) не чути.
    await _native.setProperty('audio-buffer', '0.4');
    _p.stream.playing.listen((v) {
      playing = v;
      if (v) _ended = false;
      notifyListeners();
    });
    _p.stream.buffering.listen((v) {
      buffering = v;
      notifyListeners();
    });
    _p.stream.position.listen(_onPosition);
    _p.stream.duration.listen((d) {
      duration = d;
      final s = current;
      if (s != null && d.inMilliseconds > 0 && (s.durationMs - d.inMilliseconds).abs() > 1500) {
        library.setDuration(s.id, d.inMilliseconds);
      }
      notifyListeners();
    });
    _p.stream.playlist.listen(_onMpvPlaylist);
    _p.stream.completed.listen((done) {
      if (!done) return;
      // Сюди потрапляємо лише коли наступного треку немає.
      if (sleepAfterTrack) {
        sleepAfterTrack = false;
        _applyRepeat();
      }
      if (_mpv.length <= 1) {
        _ended = true;
        playing = false;
        notifyListeners();
      }
    });
    _p.stream.error.listen((e) => debugPrint('mpv: $e'));
    library.addListener(_onLibraryChanged);
    // Повзунки еквалайзера змінюються часто — застосовуємо з невеликою затримкою.
    settings.addListener(() {
      _fxTimer?.cancel();
      _fxTimer = Timer(const Duration(milliseconds: 120), applyAudioSettings);
    });
    await _restore();
    await applyAudioSettings();
  }

  void _onPosition(Duration pos) {
    final delta = pos - position;
    // Повтор одного треку: кожне коло — нове прослуховування.
    if (_counted &&
        pos.inSeconds < 1 &&
        duration.inSeconds > 5 &&
        position > duration - const Duration(seconds: 2)) {
      _counted = false;
    }
    if (playing && delta > Duration.zero && delta < const Duration(seconds: 2)) {
      _listenedMs += delta.inMilliseconds;
      // Пишемо історію одразу (після 5 с) і оновлюємо кожні 10 с — переживе навіть аварійне закриття.
      if (_listenedMs >= 5000 && _listenedMs - _historySavedMs >= 10000 ||
          (_historyRow == null && _listenedMs >= 5000)) {
        _saveHistory();
      }
    }
    position = pos;
    // mpv звітує десятки разів на секунду — екрану стільки не треба.
    final shown = (pos - positionNotifier.value).inMilliseconds;
    if (shown < 0 || shown >= (Platform.isAndroid ? 250 : 100)) positionNotifier.value = pos;
    final s = current;
    if (s != null && !_counted) {
      final d = duration.inMilliseconds > 0 ? duration : Duration(milliseconds: s.durationMs);
      final threshold = d.inSeconds > 0 ? min(30, d.inSeconds ~/ 2) : 30;
      if (pos.inSeconds >= threshold) {
        _counted = true;
        library.markPlayed(s.id);
      }
    }
    _scheduleSave(soon: false);
  }

  /// mpv сам перейшов на наступний трек (gapless).
  void _onMpvPlaylist(mk.Playlist pl) {
    if (_mpv.length == 2 && pl.index == 1) {
      _serial(() async {
        if (_mpv.length != 2) return;
        final next = _nextIndex();
        if (next == null) return;
        index = next;
        _onTrackChanged();
        if (sleepAfterTrack) {
          // Таймер сну «після цього треку».
          sleepAfterTrack = false;
          await _p.pause();
          await _applyRepeat();
          await _p.seek(Duration.zero);
        }
        await _p.remove(0);
        _mpv.removeAt(0);
        await _syncNext();
        await applyAudioSettings();
      });
    }
  }

  void _onTrackChanged() {
    _flushHistory();
    _historyTrack = current?.id;
    _historyStart = DateTime.now();
    if (abB != null) _resetNativeAb();
    abA = null;
    abB = null;
    _counted = false;
    _ended = false;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    final s = current;
    duration = Duration(milliseconds: s?.durationMs ?? 0);
    notifyListeners();
    _scheduleSave();
  }

  /// Видалені з бібліотеки треки прибираємо з черги.
  void _onLibraryChanged() {
    if (!library.loaded) return;
    final missing = queue.where((id) => !library.byId.containsKey(id)).toSet();
    if (missing.isEmpty) {
      // Бібліотека змінюється часто (імпорт, аналіз) — плеєру важливий лише поточний трек.
      if (!identical(current, _lastCurrent)) notifyListeners();
      return;
    }
    final cur = index >= 0 && index < queue.length ? queue[index] : null;
    final curRemoved = cur != null && missing.contains(cur);
    queue = queue.where((id) => !missing.contains(id)).toList();
    _unshuffled = _unshuffled?.where((id) => !missing.contains(id)).toList();
    if (curRemoved) {
      if (queue.isEmpty) {
        stop();
      } else {
        _openAt(index.clamp(0, queue.length - 1), play: playing);
      }
    } else {
      index = cur == null ? -1 : queue.indexOf(cur);
      _serial(_syncNext);
      notifyListeners();
    }
  }

  // ---------- Внутрішнє ----------

  Future<T> _serial<T>(Future<T> Function() fn) {
    final f = _lock.then((_) => fn());
    _lock = f.then((_) {}, onError: (e) => debugPrint('player op failed: $e'));
    return f;
  }

  /// Чи відкритий файл треку зараз (грає або вже підготовлений наступним).
  bool isLoaded(int id) => _mpv.contains(id);

  mk.Media _media(int id) => mk.Media(AppPaths.song(library.byId[id]!.fileName));

  int? _nextIndex() {
    if (queue.isEmpty) return null;
    if (index + 1 < queue.length) return index + 1;
    if (repeat == LoopMode.all) return 0;
    return null;
  }

  Future<void> _syncNext() async {
    final next = _nextIndex();
    final want = next == null ? null : queue[next];
    final have = _mpv.length > 1 ? _mpv[1] : null;
    if (want == have) return;
    if (have != null) {
      await _p.remove(1);
      _mpv.removeAt(1);
    }
    if (want != null && library.byId[want] != null && _mpv.isNotEmpty) {
      await _p.add(_media(want));
      _mpv.add(want);
    }
  }

  Future<void> _openAt(int i, {bool play = true, Duration? start}) => _serial(() async {
    if (i < 0 || i >= queue.length) return;
    index = i;
    _onTrackChanged();
    final ids = [queue[i]];
    final next = _nextIndex();
    if (next != null && next != i) ids.add(queue[next]);
    _mpv
      ..clear()
      ..addAll(ids);
    await _p.open(mk.Playlist(ids.map(_media).toList()), play: play);
    await _applyRepeat();
    await applyAudioSettings();
    if (start != null && start > Duration.zero) {
      // Чекаємо, поки mpv дізнається тривалість, інакше seek ігнорується.
      try {
        if (_p.state.duration <= Duration.zero) {
          await _p.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 5));
        }
        await _p.seek(start);
        position = start;
        positionNotifier.value = start;
      } catch (_) {}
    }
  });

  /// Поки чекаємо «сон після треку», повтор вимкнено — інакше трек ніколи не закінчиться.
  Future<void> _applyRepeat() => _p.setPlaylistMode(
    !sleepAfterTrack && (repeat == LoopMode.one || (repeat == LoopMode.all && queue.length == 1))
        ? mk.PlaylistMode.single
        : mk.PlaylistMode.none,
  );

  // ---------- Керування ----------

  /// Почати відтворення списку з треку [start].
  Future<void> playSongs(List<int> ids, {int start = 0, bool? shuffled}) async {
    if (ids.isEmpty) return;
    if (shuffled != null) shuffle = shuffled;
    if (shuffle) {
      final first = shuffled == true && start == 0 ? null : ids[start.clamp(0, ids.length - 1)];
      _unshuffled = [...ids];
      final rest = [...ids]..shuffle(Random());
      if (first != null) {
        rest.remove(first);
        rest.insert(0, first);
      }
      queue = rest;
      await _openAt(0);
    } else {
      _unshuffled = null;
      queue = [...ids];
      await _openAt(start.clamp(0, ids.length - 1));
    }
  }

  Future<void> playPause() async {
    if (current == null) {
      if (library.songs.isNotEmpty) {
        await playSongs(library.songs.map((s) => s.id).toList());
      }
      return;
    }
    if (_ended) {
      await _openAt(index);
      return;
    }
    await _p.playOrPause();
  }

  Future<void> play() async => playing ? null : playPause();
  Future<void> pause() => _p.pause();

  Future<void> next() async {
    final n = _nextIndex();
    if (n != null) {
      await _openAt(n, play: true);
    } else if (queue.isNotEmpty && repeat == LoopMode.one && index + 1 >= queue.length) {
      await _openAt(0);
    }
  }

  Future<void> previous() async {
    if (position.inSeconds > 3 || queue.isEmpty) {
      await seek(Duration.zero);
      return;
    }
    if (index > 0) {
      await _openAt(index - 1);
    } else if (repeat == LoopMode.all) {
      await _openAt(queue.length - 1);
    } else {
      await seek(Duration.zero);
    }
  }

  Future<void> jumpTo(int queueIndex) => _openAt(queueIndex);

  Future<void> seek(Duration d) async {
    position = d;
    positionNotifier.value = d;
    await _p.seek(d);
  }

  Future<void> stop() async {
    await _serial(() async {
      await _p.stop();
      _mpv.clear();
    });
    queue = [];
    _unshuffled = null;
    index = -1;
    playing = false;
    position = Duration.zero;
    duration = Duration.zero;
    notifyListeners();
    _scheduleSave();
  }

  Future<void> setVolume(double v) async {
    volume = v.clamp(0.0, 1.0);
    if (volume > 0) muted = false;
    await _applyVolume();
    notifyListeners();
    _scheduleSave();
  }

  Future<void> toggleMute() async {
    muted = !muted;
    await _applyVolume();
    notifyListeners();
  }

  /// Поправка гучності в dB: вирівнювання мінус попереднє підсилення еквалайзера (проти кліпінгу).
  double get gainDb {
    var g = normalizationGain;
    if (settings.eqEnabled) g -= settings.eqGains.fold<double>(0, (a, b) => b > a ? b : a);
    return g;
  }

  bool _ducked = false;

  /// Тимчасово тихіше (говорить навігатор тощо).
  Future<void> setDucked(bool v) async {
    if (_ducked == v) return;
    _ducked = v;
    await _applyVolume();
  }

  Future<void> _applyVolume() =>
      _p.setVolume(muted ? 0 : mpvVolumeFor(volume, gainDb: gainDb, factor: _ducked ? 0.3 : 1));

  Future<void> toggleShuffle() async {
    shuffle = !shuffle;
    if (queue.isNotEmpty) {
      final cur = queue[index];
      if (shuffle) {
        // Перемішуємо все, крім поточного треку, який стає першим.
        _unshuffled = [...queue];
        final rest = [...queue]..removeAt(index);
        rest.shuffle(Random());
        queue = [cur, ...rest];
        index = 0;
      } else if (_unshuffled != null) {
        queue = _unshuffled!;
        _unshuffled = null;
        index = max(0, queue.indexOf(cur));
      }
      await _serial(_syncNext);
    }
    notifyListeners();
    _scheduleSave();
  }

  Future<void> cycleRepeat() async {
    repeat = LoopMode.values[(repeat.index + 1) % LoopMode.values.length];
    await _serial(() async {
      await _applyRepeat();
      await _syncNext();
    });
    notifyListeners();
    _scheduleSave();
  }

  // ---------- Черга ----------

  /// Вставити одразу після поточного треку.
  Future<void> playNext(List<int> ids) async {
    if (ids.isEmpty) return;
    if (current == null) return playSongs(ids);
    final curId = queue[index];
    queue.insertAll(index + 1, ids);
    if (_unshuffled != null) {
      final ui = _unshuffled!.indexOf(curId);
      _unshuffled!.insertAll(ui + 1, ids);
    }
    await _serial(_syncNext);
    notifyListeners();
    _scheduleSave();
  }

  Future<void> addToQueue(List<int> ids) async {
    if (ids.isEmpty) return;
    if (current == null) return playSongs(ids);
    queue.addAll(ids);
    _unshuffled?.addAll(ids);
    await _serial(_syncNext);
    notifyListeners();
    _scheduleSave();
  }

  Future<void> removeFromQueue(int i) async {
    if (i < 0 || i >= queue.length) return;
    if (i == index) {
      final id = queue.removeAt(i);
      _unshuffled?.remove(id);
      if (queue.isEmpty) return stop();
      await _openAt(min(i, queue.length - 1), play: playing);
      return;
    }
    final id = queue.removeAt(i);
    _unshuffled?.remove(id);
    if (i < index) index--;
    await _serial(_syncNext);
    notifyListeners();
    _scheduleSave();
  }

  Future<void> moveInQueue(int from, int to) async {
    if (from == to || from < 0 || from >= queue.length) return;
    final cur = queue[index];
    final id = queue.removeAt(from);
    queue.insert(to.clamp(0, queue.length), id);
    index = queue.indexOf(cur);
    await _serial(_syncNext);
    notifyListeners();
    _scheduleSave();
  }

  /// Прибрати все, що після поточного треку.
  Future<void> clearUpNext() async {
    if (index < 0) return;
    queue = queue.sublist(0, index + 1);
    _unshuffled = null;
    await _serial(_syncNext);
    notifyListeners();
    _scheduleSave();
  }

  // ---------- Звукові ефекти, A–B, таймер сну, історія ----------

  static const eqFreqs = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

  /// Точки A–B повтору поточного треку.
  Duration? abA, abB;

  /// Таймер сну: час спрацювання або «після поточного треку».
  DateTime? sleepAt;
  bool sleepAfterTrack = false;
  Timer? _sleepTimer;
  int _sleepToken = 0;

  int _listenedMs = 0;
  int? _historyTrack;
  DateTime? _historyStart;
  int? _historyRow;
  int _historySavedMs = 0;
  bool _historySaving = false;

  Future<void> _saveHistory() async {
    final id = _historyTrack, at = _historyStart;
    if (id == null || at == null || _historySaving) return;
    _historySaving = true;
    final ms = _listenedMs;
    try {
      _historyRow = await library.saveHistory(_historyRow, id, at, ms);
      _historySavedMs = ms;
    } finally {
      _historySaving = false;
    }
  }

  String? _lastAf;
  Timer? _fxTimer;

  mk.NativePlayer get _native => _p.platform as mk.NativePlayer;

  /// Поправка гучності для поточного треку (вирівнювання), dB.
  double get normalizationGain {
    final l = current?.loudness;
    if (!settings.normalizeVolume || l == null) return 0;
    // Ціль -11 dB (наша шкала RMS): типові сучасні треки майже не змінюються,
    // надто гучні трохи приглушуються, тихі старі записи підтягуються.
    return (-11.0 - l).clamp(-8.0, 6.0);
  }

  /// Еквалайзер, вирівнювання гучності, швидкість — усе через фільтри mpv.
  Future<void> applyAudioSettings() async {
    try {
      // У вбудованій libmpv немає фільтра volume, тому поправка гучності (вирівнювання
      // та попереднє підсилення еквалайзера) йде через гучність самого mpv — див. _applyVolume.
      // Фільтр equalizer працює лише з float planar, тож спершу явно конвертуємо формат.
      final filters = <String>[];
      if (settings.eqEnabled) {
        for (var i = 0; i < 10; i++) {
          final g = settings.eqGains[i];
          if (g.abs() < 0.05) continue;
          filters.add('equalizer=f=${eqFreqs[i]}:t=o:w=1:g=${g.toStringAsFixed(1)}');
        }
      }
      final af = filters.isEmpty ? '' : 'format=format=floatp,${filters.join(',')}';
      if (af != _lastAf) {
        _lastAf = af;
        await _native.setProperty('af', af);
      }
      await _applyVolume();
      await _native.setProperty('audio-pitch-correction', settings.keepPitch ? 'yes' : 'no');
      await _p.setRate(settings.speed);
    } catch (e) {
      debugPrint('audio settings failed: $e');
    }
  }

  /// Кнопка A–B: перше натискання — точка A, друге — B, третє — скинути.
  Future<void> toggleAbLoop() async {
    if (current == null) return;
    String secs(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(3);
    if (abA == null) {
      abA = position;
    } else if (abB == null) {
      if (position <= abA! + const Duration(milliseconds: 500)) return;
      abB = position;
      await _native.setProperty('ab-loop-a', secs(abA!));
      await _native.setProperty('ab-loop-b', secs(abB!));
      await seek(abA!);
    } else {
      await clearAbLoop();
      return;
    }
    notifyListeners();
  }

  Future<void> _resetNativeAb() async {
    await _native.setProperty('ab-loop-a', 'no');
    await _native.setProperty('ab-loop-b', 'no');
  }

  Future<void> clearAbLoop() async {
    abA = null;
    abB = null;
    await _resetNativeAb();
    notifyListeners();
  }

  /// [after] = null скасовує таймер; [endOfTrack] — зупинитись після поточного треку.
  void setSleepTimer(Duration? after, {bool endOfTrack = false}) {
    _sleepTimer?.cancel();
    _sleepToken++;
    sleepAt = null;
    sleepAfterTrack = endOfTrack;
    _applyRepeat();
    if (after != null) {
      sleepAt = DateTime.now().add(after);
      _sleepTimer = Timer(after, _sleepFadeOut);
    }
    notifyListeners();
  }

  /// Плавно приглушує звук за 8 секунд і ставить на паузу.
  Future<void> _sleepFadeOut() async {
    sleepAt = null;
    final token = _sleepToken;
    notifyListeners();
    const steps = 40;
    final db = gainDb;
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // Користувач міг скасувати чи поставити новий таймер.
      if (token != _sleepToken) {
        await _applyVolume();
        return;
      }
      await _p.setVolume(muted ? 0 : mpvVolumeFor(volume, gainDb: db, factor: 1 - i / steps));
    }
    await _p.pause();
    await _applyVolume();
    notifyListeners();
  }

  Future<void> _flushHistory() async {
    final id = _historyTrack, at = _historyStart, row = _historyRow, ms = _listenedMs;
    _listenedMs = 0;
    _historyRow = null;
    _historySavedMs = 0;
    if (id != null && at != null && ms >= 5000) await library.saveHistory(row, id, at, ms);
  }

  // ---------- Збереження стану між запусками ----------

  /// Зміни користувача пишемо за 2 с, саму лише позицію — раз на 10 с (у файлі вся черга,
  /// на телефоні зайві записи відчутні). Активний таймер не відкладаємо, інакше стан не зберігся б ніколи.
  void _scheduleSave({bool soon = true}) {
    if (_saveTimer?.isActive ?? false) {
      if (!soon || _saveSoon) return;
      _saveTimer!.cancel();
    }
    _saveSoon = soon;
    _saveTimer = Timer(Duration(seconds: soon ? 2 : 10), saveState);
  }

  bool _saveSoon = false;

  /// Перед виходом: записати історію й стан.
  Future<void> shutdown() async {
    await _flushHistory();
    await saveState();
  }

  Future<void> _writing = Future.value();

  Future<void> saveState() async {
    _saveTimer?.cancel();
    final j = {
      'queue': queue,
      'unshuffled': _unshuffled,
      'index': index,
      'positionMs': position.inMilliseconds,
      'shuffle': shuffle,
      'repeat': repeat.name,
      'volume': volume,
      'volumeCurve': 2,
    };
    try {
      await (_writing = _writing.then((_) => writeAtomic(AppPaths.stateFile(), jsonEncode(j))));
    } catch (e) {
      _writing = Future.value();
      debugPrint('state save failed: $e');
    }
  }

  Future<void> _restore() async {
    try {
      final f = File(AppPaths.stateFile());
      if (!await f.exists()) {
        await _applyVolume();
        return;
      }
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final saved = (j['volume'] as num?)?.toDouble();
      if (saved != null) volume = (j['volumeCurve'] == 2 ? saved : migrateOldSlider(saved)).clamp(0.0, 1.0);
      shuffle = j['shuffle'] as bool? ?? false;
      repeat = LoopMode.values.asNameMap()[j['repeat']] ?? LoopMode.off;
      await _applyVolume();
      final q = (j['queue'] as List?)?.cast<int>().where(library.byId.containsKey).toList() ?? [];
      final u = (j['unshuffled'] as List?)?.cast<int>().where(library.byId.containsKey).toList();
      final i = j['index'] as int? ?? -1;
      if (q.isNotEmpty && i >= 0 && i < q.length) {
        queue = q;
        _unshuffled = u;
        await _openAt(i, play: false, start: Duration(milliseconds: j['positionMs'] as int? ?? 0));
      }
    } catch (e) {
      debugPrint('state restore failed: $e');
    }
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    await _flushHistory();
    await saveState();
    await _p.dispose();
    super.dispose();
  }
}
