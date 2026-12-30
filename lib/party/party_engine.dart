import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../audio/player_engine.dart';
import '../audio/volume.dart';
import '../core/log.dart';
import '../core/paths.dart';
import '../data/db.dart';
import 'party_set.dart';

/// mpv лише для звуку (вбудовані обкладинки не декодуємо).
mk.Player _audioOnlyPlayer() {
  final p = mk.Player(configuration: const mk.PlayerConfiguration(logLevel: mk.MPVLogLevel.error));
  (p.platform as mk.NativePlayer).setProperty('vid', 'no');
  return p;
}

/// Одна «дека» (окремий mpv) — дві потрібні для crossfade між треками.
class _Deck {
  _Deck(this.name);
  final String name;

  /// Плеєр створюється з першим треком сету: п'ять зайвих mpv при кожному запуску
  /// застосунку помітно гальмували старт на телефоні.
  late final mk.Player p = _create();
  bool created = false;

  /// Змінюється з кожним запуском і зупинкою: запуск, який ще чекає на mpv, бачить, що він уже зайвий.
  int token = 0;
  void Function(_Deck d)? onCreated;

  mk.Player _create() {
    created = true;
    final player = _audioOnlyPlayer();
    scheduleMicrotask(() => onCreated?.call(this));
    return player;
  }

  SetBlock? block;
  Song? song;
  bool active = false;

  /// Гучність блоку (з dB) і поточний рівень фейду 0..1.
  double gain = 1;
  double fade = 1;
  double _from = 1, _to = 1;
  int _rampStart = 0, _rampMs = 0;
  VoidCallback? _onRampDone;

  double? lastVolume;
  int lastPosMs = 0;
  final Set<int> firedCues = {};

  void ramp(double to, int ms, int now, {VoidCallback? done}) {
    _from = fade;
    _to = to;
    _rampStart = now;
    _rampMs = max(1, ms);
    _onRampDone = done;
  }

  /// Повертає true, якщо фейд щойно завершився.
  void step(int now) {
    if (_rampMs == 0) return;
    final x = ((now - _rampStart) / _rampMs).clamp(0.0, 1.0);
    // Equal-power крива — під час crossfade гучність не «провалюється» посередині.
    fade = _to >= _from ? _from + (_to - _from) * sin(x * pi / 2) : _to + (_from - _to) * cos(x * pi / 2);
    if (x >= 1) {
      fade = _to;
      _rampMs = 0;
      final cb = _onRampDone;
      _onRampDone = null;
      cb?.call();
    }
  }

  bool get ramping => _rampMs != 0;
}

enum PartyPhase { idle, running, finished }

/// Виконує сет: блоки по черзі, переходи, утримання, ефекти й ручне керування діджея.
class PartyEngine extends ChangeNotifier {
  PartyEngine(this.store, this.player);
  final PartyStore store;
  final PlayerEngine player;

  final _decks = [_Deck('A'), _Deck('B')];
  List<mk.Player>? _fxPlayers;

  /// Плеєри звукових ефектів; порожньо, поки жодного ефекту не вмикали.
  List<mk.Player> get _fx => _fxPlayers ?? const [];
  int _fxNext = 0;
  final List<mk.Player> _pausedFx = [];

  PartySet? set;
  int index = -1;
  PartyPhase phase = PartyPhase.idle;
  bool paused = false;

  /// Гучність музики й ефектів (повзунки live-екрана), 0..1.
  double musicVolume = 0.85;
  double fxVolume = 0.85;

  /// Приглушення музики під час оголошення.
  double _duck = 1;

  /// Внутрішній годинник сету (мс) — стоїть, поки сет на паузі.
  int _clock = 0;
  int? _lastTick;
  Timer? _ticker;
  int _run = 0;

  /// Дедлайни поточного блоку за годинником сету.
  int? _blockEndsAt;
  int _blockStartedAt = 0;
  String? waitingLabel;

  /// Блок, що завершується (його дека ще звучить під час crossfade).
  bool _ending = false;

  final positionNotifier = ValueNotifier<int>(0);

  bool get running => phase == PartyPhase.running;
  SetBlock? get block => set != null && index >= 0 && index < set!.blocks.length ? set!.blocks[index] : null;
  SetBlock? get nextBlock {
    if (set == null) return null;
    for (var i = index + 1; i < set!.blocks.length; i++) {
      if (set!.blocks[i].kind != BlockKind.transition) return set!.blocks[i];
    }
    return null;
  }

  _Deck? get _main => _decks.where((d) => d.active && !_isOutgoing(d)).firstOrNull ?? _decks.where((d) => d.active).firstOrNull;
  final Set<_Deck> _outgoing = {};
  bool _isOutgoing(_Deck d) => _outgoing.contains(d);

  Song? get currentSong => _main?.song;

  /// Мс, що лишилися в поточному блоці (null — чекаємо «Далі»).
  int? get remainingMs {
    final b = block;
    if (b == null) return null;
    if (b.kind == BlockKind.hold) return null;
    final d = _main;
    if (b.kind == BlockKind.track && d != null && d.block == b) {
      final end = _trackEnd(d);
      return max(0, end - _pos(d));
    }
    if (_blockEndsAt != null) return max(0, _blockEndsAt! - _clock);
    return null;
  }

  /// Скільки пройшло в поточному блоці, мс.
  int get elapsedMs {
    final b = block;
    final d = _main;
    if (b != null && (b.kind == BlockKind.track || b.kind == BlockKind.hold) && d != null && d.block == b) {
      return max(0, _pos(d) - b.cueInMs);
    }
    return _clock - _blockStartedAt;
  }

  /// Повна тривалість поточного блоку, мс (для смуги прогресу).
  int? get blockLengthMs {
    final b = block;
    if (b == null) return null;
    final d = _main;
    if (b.kind == BlockKind.track && d != null) return max(1, _trackEnd(d) - b.cueInMs);
    if (_blockEndsAt != null) return max(1, _blockEndsAt! - _blockStartedAt);
    return null;
  }

  Future<void> init() async {
    for (final d in _decks) {
      d.onCreated = (d) {
        d.p.stream.completed.listen((done) {
          if (done && d.active && running && !paused) _onDeckCompleted(d);
        });
        d.p.stream.error.listen((e) => AppLog.w('party', 'дека ${d.name}: $e'));
      };
    }
  }

  // ---------------- Керування ----------------

  Future<void> start(PartySet s, {int from = 0}) async {
    await stopNow();
    _run++;
    set = s;
    phase = PartyPhase.running;
    paused = false;
    _clock = 0;
    _lastTick = null;
    if (player.playing) await player.pause();
    AppLog.i('party', 'Старт сету «${s.name}» з блоку ${from + 1}');
    _ticker = Timer.periodic(const Duration(milliseconds: 40), (_) => _tick());
    await _enter(from);
  }

  /// «Далі»: завершити поточний блок (утримання — відпустити) з урахуванням переходу.
  Future<void> next() async {
    final b = block;
    if (!running || b == null) return;
    if (paused) await togglePause();
    switch (b.kind) {
      case BlockKind.track || BlockKind.hold:
        final d = _main;
        if (d != null && d.block == b) {
          await _clearLoop(d);
          _endTrack(d);
        } else {
          await _enter(index + 1);
        }
      default:
        await _enter(index + 1);
    }
  }

  /// «Пропустити»: різко (за 0.3 с) прибрати поточне й перейти до наступного блоку без переходів.
  Future<void> skip() async {
    if (!running) return;
    if (paused) await togglePause();
    for (final d in _decks.where((d) => d.active)) {
      _fadeOutAndStop(d, 300);
    }
    var i = index + 1;
    while (set != null && i < set!.blocks.length && set!.blocks[i].kind == BlockKind.transition) {
      i++;
    }
    await _enter(i);
  }

  Future<void> togglePause() async {
    if (!running) return;
    paused = !paused;
    for (final d in _decks.where((d) => d.active)) {
      paused ? await d.p.pause() : await d.p.play();
    }
    if (paused) {
      _pausedFx
        ..clear()
        ..addAll(_fx.where((f) => f.state.playing));
      for (final f in _pausedFx) {
        await f.pause();
      }
    } else {
      for (final f in _pausedFx) {
        await f.play();
      }
      _pausedFx.clear();
    }
    notifyListeners();
  }

  /// Аварійна зупинка: усе приглушується за 2 с і зупиняється.
  Future<void> emergencyStop() async {
    if (!running) return;
    AppLog.i('party', 'Аварійна зупинка');
    if (paused) await togglePause();
    // Годинник зупиняємо одразу: фейд робимо тут самі, без паралельних змін гучності з таймера.
    _ticker?.cancel();
    _ticker = null;
    final decks = _decks.where((d) => d.active).toList();
    final start = {for (final d in decks) d: d.fade};
    final fx = _fx.where((f) => f.state.playing).toList();
    for (var i = 1; i <= 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final k = 1 - i / 20;
      for (final d in decks) {
        d.fade = start[d]! * k;
        _applyDeckVolume(d);
      }
      for (final f in fx) {
        await f.setVolume(mpvVolumeFor(fxVolume, factor: k));
      }
    }
    await stopNow();
    for (final f in _fx) {
      await f.setVolume(mpvVolumeFor(fxVolume));
    }
  }

  /// Перейти до блоку [i] (з live-екрана).
  Future<void> jumpTo(int i) async {
    if (!running) return;
    if (paused) await togglePause();
    for (final d in _decks.where((d) => d.active)) {
      _fadeOutAndStop(d, 400);
    }
    await _enter(i);
  }

  Future<void> stopNow() async {
    _ticker?.cancel();
    _ticker = null;
    // Зупиняємо лише плеєри, у яких щось відкрито, і по черзі.
    for (final d in _decks) {
      d.token++;
      final had = d.created && d.p.state.playlist.medias.isNotEmpty;
      d.active = false;
      d.block = null;
      d.song = null;
      if (had) {
        AppLog.i('party', 'stop дека ${d.name}');
        await d.p.stop();
      }
    }
    _outgoing.clear();
    for (var i = 0; i < _fx.length; i++) {
      if (_fx[i].state.playlist.medias.isNotEmpty) {
        AppLog.i('party', 'stop fx $i');
        await _fx[i].stop();
      }
    }
    AppLog.i('party', 'Сет зупинено');
    _duck = 1;
    if (phase == PartyPhase.running) phase = PartyPhase.finished;
    paused = false;
    waitingLabel = null;
    notifyListeners();
  }

  void setMusicVolume(double v) {
    musicVolume = v.clamp(0.0, 1.0);
    notifyListeners();
  }

  void setFxVolume(double v) {
    fxVolume = v.clamp(0.0, 1.0);
    for (final f in _fx) {
      f.setVolume(mpvVolumeFor(fxVolume));
    }
    notifyListeners();
  }

  /// Soundboard / ефект: відтворити звук поверх музики. Завершується, коли звук скінчився.
  Future<void> playSound(String? soundId, {double gainDb = 0}) async {
    final s = store.sound(soundId);
    if (s == null) return;
    _fxPlayers ??= List.generate(3, (_) => _audioOnlyPlayer());
    final f = _fx[_fxNext];
    _fxNext = (_fxNext + 1) % _fx.length;
    await f.setVolume(mpvVolumeFor(fxVolume, gainDb: gainDb));
    await f.open(mk.Media(s.path));
    try {
      final d = await f.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 3));
      if (s.durationMs == 0) s.durationMs = d.inMilliseconds;
      await f.stream.completed.firstWhere((c) => c).timeout(d + const Duration(seconds: 2));
    } catch (_) {}
  }

  // ---------------- Блоки ----------------

  Future<void> _enter(int i, {int? fadeInOverride}) async {
    final s = set;
    if (s == null || !running) return;
    if (i >= s.blocks.length) {
      _finishSet();
      return;
    }
    index = i;
    _ending = false;
    _blockStartedAt = _clock;
    _blockEndsAt = null;
    waitingLabel = null;
    final b = s.blocks[i];
    notifyListeners();
    switch (b.kind) {
      case BlockKind.track:
        final song = store.song(b.songHash);
        if (song == null) {
          AppLog.w('party', 'Трек блоку ${i + 1} відсутній у бібліотеці — пропускаю');
          return _enter(i + 1);
        }
        await _startTrack(b, song, fadeIn: fadeInOverride ?? b.fadeInMs);
      case BlockKind.hold:
        final song = store.song(b.songHash);
        waitingLabel = 'Утримання — натисніть «Далі»';
        if (song != null) {
          final d = await _startTrack(b, song, fadeIn: fadeInOverride ?? b.fadeInMs);
          await _setLoop(d, b, song);
        }
      case BlockKind.pause:
        _blockEndsAt = _clock + b.durationMs;
      case BlockKind.effect:
        final snd = store.sound(b.soundId);
        if (b.wait) {
          _blockEndsAt = _clock + max(300, snd?.durationMs ?? 0);
          unawaited(playSound(b.soundId, gainDb: b.gainDb).then((_) => _blockDone(i)));
        } else {
          unawaited(playSound(b.soundId, gainDb: b.gainDb));
          return _enter(i + 1);
        }
      case BlockKind.announce:
        final snd = store.sound(b.soundId);
        if (b.duckMusic) _duck = 0.25;
        final f = playSound(b.soundId, gainDb: b.gainDb).then((_) => _duck = 1);
        if (b.wait) {
          _blockEndsAt = _clock + max(300, snd?.durationMs ?? 0);
          unawaited(f.then((_) => _blockDone(i)));
        } else {
          unawaited(f);
          return _enter(i + 1);
        }
      case BlockKind.transition:
        // Перехід без треку перед ним (наприклад, після паузи): fade out того, що звучить, і пауза.
        final playingDeck = _decks.where((d) => d.active).firstOrNull;
        if (b.transition == TransitionKind.fadeOutPause) {
          if (playingDeck != null) _fadeOutAndStop(playingDeck, b.durationMs);
          _blockEndsAt = _clock + b.durationMs + b.pauseMs;
        } else {
          if (playingDeck != null) _fadeOutAndStop(playingDeck, b.transition == TransitionKind.cut ? 50 : b.durationMs);
          return _enter(i + 1, fadeInOverride: b.transition == TransitionKind.crossfade ? b.durationMs : 0);
        }
    }
    notifyListeners();
  }

  /// Блок з дедлайном завершився сам (ефект, оголошення).
  void _blockDone(int i) {
    if (running && index == i && !paused) {
      _blockEndsAt = null;
      _enter(i + 1);
    }
  }

  Future<_Deck> _startTrack(SetBlock b, Song song, {required int fadeIn}) async {
    // Вільна дека — та, що не звучить; якщо обидві зайняті, перериваємо найстаршу.
    final d = _decks.firstWhere((d) => !d.active, orElse: () {
      final old = _decks.firstWhere(_isOutgoing, orElse: () => _decks.first);
      _outgoing.remove(old);
      return old;
    });
    final token = ++d.token;
    // Поки mpv готувався, сет могли зупинити чи перейти далі.
    bool stale() {
      if (d.token == token) return false;
      if (!d.active) d.p.stop();
      return true;
    }

    d
      ..active = true
      ..block = b
      ..song = song
      ..gain = dbToAmplitude(b.gainDb)
      ..fade = fadeIn > 0 ? 0 : 1
      ..lastPosMs = b.cueInMs
      ..firedCues.clear();
    if (fadeIn > 0) d.ramp(1, fadeIn, _clock);
    _applyDeckVolume(d);
    // Після утримання, яке пропустили чи перестрибнули, на деці лишався б A–B цикл.
    await _clearLoop(d);
    if (stale()) return d;
    await d.p.open(mk.Media(AppPaths.song(song.fileName)), play: false);
    if (stale()) return d;
    if (b.cueInMs > 0) {
      try {
        await d.p.stream.duration.firstWhere((x) => x > Duration.zero).timeout(const Duration(seconds: 5));
        await d.p.seek(Duration(milliseconds: b.cueInMs));
      } catch (_) {}
    }
    if (stale()) return d;
    if (!paused) await d.p.play();
    AppLog.i('party', '▶ ${song.title} (дека ${d.name})');
    return d;
  }

  Future<void> _setLoop(_Deck d, SetBlock b, Song song) async {
    final from = b.cueInMs / 1000;
    final to = (b.cueOutMs ?? song.durationMs) / 1000;
    if (to - from < 0.2) return;
    final n = d.p.platform as mk.NativePlayer;
    await n.setProperty('ab-loop-a', from.toStringAsFixed(3));
    await n.setProperty('ab-loop-b', to.toStringAsFixed(3));
  }

  Future<void> _clearLoop(_Deck d) async {
    final n = d.p.platform as mk.NativePlayer;
    await n.setProperty('ab-loop-a', 'no');
    await n.setProperty('ab-loop-b', 'no');
  }

  int _pos(_Deck d) => d.p.state.position.inMilliseconds;

  int _trackEnd(_Deck d) {
    final total = d.p.state.duration.inMilliseconds > 0 ? d.p.state.duration.inMilliseconds : (d.song?.durationMs ?? 0);
    final out = d.block?.cueOutMs;
    return out != null && out < total ? out : total;
  }

  /// Перехід після блоку [i]: найближчий transition-блок, що стоїть одразу за ним.
  SetBlock? _transitionAfter(int i) {
    final s = set;
    if (s == null || i + 1 >= s.blocks.length) return null;
    final b = s.blocks[i + 1];
    return b.kind == BlockKind.transition ? b : null;
  }

  /// Скільки мс до кінця треку треба почати вихід (crossfade або fade out).
  int _outroLead(_Deck d) {
    final t = _transitionAfter(index);
    if (t != null) {
      return switch (t.transition) {
        TransitionKind.crossfade => t.durationMs,
        TransitionKind.fadeOutPause => t.durationMs,
        TransitionKind.cut => 0,
      };
    }
    return d.block?.fadeOutMs ?? 0;
  }

  /// Трек закінчується (сам або за «Далі»): запускаємо перехід і наступний блок.
  void _endTrack(_Deck d) {
    if (_ending) return;
    _ending = true;
    final t = _transitionAfter(index);
    final after = t == null ? index + 1 : index + 2;
    if (t == null) {
      final fo = d.block?.fadeOutMs ?? 0;
      if (fo > 0) {
        _fadeOutAndStop(d, fo, then: () => _enter(after));
      } else {
        _stopDeck(d);
        _enter(after);
      }
      return;
    }
    switch (t.transition) {
      case TransitionKind.cut:
        _stopDeck(d);
        _enter(after);
      case TransitionKind.crossfade:
        _fadeOutAndStop(d, t.durationMs);
        _enter(after, fadeInOverride: t.durationMs);
      case TransitionKind.fadeOutPause:
        index = index + 1; // показуємо перехід як поточний блок
        _blockStartedAt = _clock;
        _blockEndsAt = _clock + t.durationMs + t.pauseMs;
        waitingLabel = null;
        _fadeOutAndStop(d, t.durationMs);
        notifyListeners();
    }
  }

  void _onDeckCompleted(_Deck d) {
    if (_isOutgoing(d)) {
      _stopDeck(d);
      return;
    }
    final b = d.block;
    if (b != null && b == block && (b.kind == BlockKind.track || b.kind == BlockKind.hold)) _endTrack(d);
  }

  void _fadeOutAndStop(_Deck d, int ms, {VoidCallback? then}) {
    if (!d.active) {
      then?.call();
      return;
    }
    _outgoing.add(d);
    d.ramp(0, ms, _clock, done: () {
      _stopDeck(d);
      then?.call();
    });
  }

  void _stopDeck(_Deck d) {
    _outgoing.remove(d);
    d.active = false;
    d.block = null;
    d.song = null;
    d.token++;
    if (d.created) d.p.stop();
  }

  void _finishSet() {
    AppLog.i('party', 'Сет завершено');
    final playingDeck = _decks.where((d) => d.active).toList();
    for (final d in playingDeck) {
      _fadeOutAndStop(d, 1500);
    }
    index = set?.blocks.length ?? -1;
    final run = _run;
    Future<void>.delayed(const Duration(milliseconds: 1700), () {
      if (run != _run) return; // сет уже запустили знову
      _ticker?.cancel();
      _ticker = null;
      phase = PartyPhase.finished;
      notifyListeners();
    });
    notifyListeners();
  }

  void _applyDeckVolume(_Deck d) {
    final v = mpvVolumeFor(musicVolume, factor: d.gain * d.fade * _duck);
    if (v == d.lastVolume) return;
    d.lastVolume = v;
    d.p.setVolume(v);
  }

  // ---------------- Годинник ----------------

  int _notifyAcc = 0;

  void _tick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final dt = _lastTick == null ? 0 : now - _lastTick!;
    _lastTick = now;
    if (paused || !running) return;
    _clock += dt;

    for (final d in _decks) {
      if (!d.active) continue;
      d.step(_clock);
      if (d.active) _applyDeckVolume(d);
    }

    final b = block;
    final d = _main;
    if (b != null && d != null && d.block == b && !_ending) {
      final pos = _pos(d);
      // Ефекти в певний момент треку.
      for (final c in b.cues) {
        if (!d.firedCues.contains(c.atMs) && c.atMs > d.lastPosMs - 50 && c.atMs <= pos && pos - c.atMs < 1500) {
          d.firedCues.add(c.atMs);
          playSound(c.soundId);
        }
      }
      d.lastPosMs = pos;
      if (b.kind == BlockKind.track && pos > 0) {
        final end = _trackEnd(d);
        if (end > 0 && pos >= end - _outroLead(d)) _endTrack(d);
      }
    }

    if (_blockEndsAt != null && _clock >= _blockEndsAt! && b != null) {
      _blockEndsAt = null;
      _enter(index + 1);
    }

    positionNotifier.value = _clock;
    _notifyAcc += dt;
    if (_notifyAcc >= 250) {
      _notifyAcc = 0;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    for (final d in _decks) {
      if (d.created) d.p.dispose();
    }
    for (final f in _fx) {
      f.dispose();
    }
    super.dispose();
  }
}
