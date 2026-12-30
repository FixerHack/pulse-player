import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';

import '../core/paths.dart';
import '../data/library.dart';
import '../party/party_engine.dart';
import 'player_engine.dart';

/// Android: фонове відтворення, сповіщення з кнопками, екран блокування,
/// кнопки навушників і Bluetooth. Весь стан береться з нашого PlayerEngine.
class PulseAudioHandler extends BaseAudioHandler with SeekHandler {
  PulseAudioHandler(this.player, this.party) {
    player.addListener(_sync);
    party.addListener(_sync);
    player.positionNotifier.addListener(_syncPosition);
    _sync();
  }

  final PlayerEngine player;
  final PartyEngine party;

  /// Під час сету звучать деки Party Mode: без цього система вважала б, що музики немає,
  /// і могла б зупинити застосунок із вимкненим екраном.
  bool get _playing => party.running ? !party.paused : player.playing;

  Object? _lastItem;
  Object? _lastState;
  DateTime _pushedAt = DateTime(0);
  Duration _pushedPosition = Duration.zero;

  static Future<void> start(PlayerEngine player, PartyEngine party) => AudioService.init(
    builder: () => PulseAudioHandler(player, party),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.pulse.player.playback',
      androidNotificationChannelName: 'Відтворення',
      androidNotificationIcon: 'drawable/ic_stat_pulse',
      // Інакше після дзвінка музика продовжувалася б без захисту системи: Android 12+ не дає
      // знову запустити службу з фону, і відтворення могло б раптово обірватися.
      androidStopForegroundOnPause: false,
    ),
  );

  void _sync() {
    final set = party.running ? party.set : null;
    final s = set != null ? null : player.current;
    // Назву чи обкладинку могли змінити й під час відтворення.
    final item = set != null
        ? (set.id, set.name)
        : s == null
        ? null
        : (s.id, s.title, s.artist, s.album, s.durationMs, s.coverFile);
    if (item != _lastItem) {
      _lastItem = item;
      if (set != null) {
        mediaItem.add(MediaItem(id: set.id, title: set.name, artist: 'Party Mode'));
      } else if (s == null) {
        mediaItem.add(null);
      } else {
        final cover = AppPaths.cover(s.coverFile);
        mediaItem.add(
          MediaItem(
            id: '${s.id}',
            title: s.title,
            artist: displayArtist(s),
            album: s.album.isEmpty ? null : s.album,
            duration: s.durationMs > 0 ? Duration(milliseconds: s.durationMs) : null,
            artUri: cover != null && File(cover).existsSync() ? Uri.file(cover) : null,
          ),
        );
      }
    }
    // Плеєр сповіщає і про речі, яких у шторці не видно.
    final p = player;
    final state = (item == null, _playing, p.buffering, p.repeat, p.shuffle, p.settings.speed, item);
    if (state == _lastState) return;
    _lastState = state;
    _pushState();
  }

  /// Позицію система «докручує» сама — повідомляємо лише про стрибки (перемотування, A–B, нове коло).
  void _syncPosition() {
    if (party.running) return;
    final p = player;
    final passed = p.playing ? DateTime.now().difference(_pushedAt) * p.settings.speed : Duration.zero;
    if ((p.position - _pushedPosition - passed).inMilliseconds.abs() > 1500) _pushState();
  }

  void _pushState() {
    final p = player;
    _pushedAt = DateTime.now();
    _pushedPosition = p.position;
    final hasTrack = p.current != null || party.running;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (_playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: !hasTrack
            ? AudioProcessingState.idle
            : (p.buffering ? AudioProcessingState.buffering : AudioProcessingState.ready),
        playing: _playing,
        updatePosition: p.position,
        speed: p.playing ? p.settings.speed : 0.0,
        repeatMode: switch (p.repeat) {
          LoopMode.off => AudioServiceRepeatMode.none,
          LoopMode.all => AudioServiceRepeatMode.all,
          LoopMode.one => AudioServiceRepeatMode.one,
        },
        shuffleMode: p.shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      ),
    );
  }

  @override
  Future<void> play() async {
    if (!party.running) return player.play();
    if (party.paused) await party.togglePause();
  }

  @override
  Future<void> pause() async {
    if (!party.running) return player.pause();
    if (!party.paused) await party.togglePause();
  }

  @override
  Future<void> stop() => pause();

  @override
  Future<void> skipToNext() => party.running ? party.next() : player.next();

  @override
  Future<void> skipToPrevious() async {
    if (!party.running) await player.previous();
  }

  @override
  Future<void> seek(Duration position) async {
    if (!party.running) await player.seek(position);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if ((shuffleMode != AudioServiceShuffleMode.none) != player.shuffle) await player.toggleShuffle();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final want = switch (repeatMode) {
      AudioServiceRepeatMode.none => LoopMode.off,
      AudioServiceRepeatMode.one => LoopMode.one,
      _ => LoopMode.all,
    };
    while (player.repeat != want) {
      await player.cycleRepeat();
    }
  }
}

/// Аудіофокус Android: пауза на дзвінок чи іншу музику, тихіше під час підказок навігатора,
/// пауза, коли висмикнули навушники.
class AudioFocus {
  AudioFocus(this.player, this.party);
  final PlayerEngine player;
  final PartyEngine party;

  bool get _playing => party.running ? !party.paused : player.playing;

  Future<void> _pause() async {
    if (!party.running) return player.pause();
    if (!party.paused) await party.togglePause();
  }

  bool _resume = false;
  bool _active = false;

  Future<void> init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    session.becomingNoisyEventStream.listen((_) {
      _resume = false;
      _pause();
    });
    session.interruptionEventStream.listen((e) {
      if (e.type == AudioInterruptionType.duck) {
        player.setDucked(e.begin);
      } else if (e.begin) {
        _resume = _playing;
        _active = false;
        // Після приглушення може одразу прийти повна втрата фокуса — кінець приглушення вже не надійде.
        player.setDucked(false);
        _pause();
      } else if (_resume && e.type == AudioInterruptionType.pause) {
        // Дзвінок закінчився — продовжуємо, якщо самі ж і поставили на паузу.
        _resume = false;
        if (!party.running) {
          player.play();
        } else if (party.paused) {
          party.togglePause();
        }
      }
    });
    Future<void> onChange() async {
      if (!_playing || _active) return;
      _active = true;
      _resume = false;
      try {
        await session.setActive(true);
      } catch (e) {
        debugPrint('audio focus failed: $e');
      }
    }

    player.addListener(() => unawaited(onChange()));
    party.addListener(() => unawaited(onChange()));
  }
}
