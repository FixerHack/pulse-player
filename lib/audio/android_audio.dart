import 'dart:io';

import 'package:audio_service/audio_service.dart';

import '../core/paths.dart';
import '../data/library.dart';
import 'player_engine.dart';

/// Android: фонове відтворення, сповіщення з кнопками, екран блокування,
/// кнопки навушників і Bluetooth. Весь стан береться з нашого PlayerEngine.
class PulseAudioHandler extends BaseAudioHandler with SeekHandler {
  PulseAudioHandler(this.player) {
    player.addListener(_sync);
    player.positionNotifier.addListener(_syncPosition);
    _sync();
  }

  final PlayerEngine player;
  int? _lastId;
  DateTime _lastPositionPush = DateTime(0);

  static Future<void> start(PlayerEngine player) => AudioService.init(
    builder: () => PulseAudioHandler(player),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.pulse.player.playback',
      androidNotificationChannelName: 'Відтворення',
      androidNotificationIcon: 'drawable/ic_stat_pulse',
      // Сповіщення можна змахнути, коли музика на паузі.
      androidStopForegroundOnPause: true,
    ),
  );

  void _sync() {
    final s = player.current;
    if (s?.id != _lastId) {
      _lastId = s?.id;
      if (s == null) {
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
    _pushState();
  }

  /// Позицію в шторці оновлюємо не частіше ніж раз на секунду — система сама її «докручує».
  void _syncPosition() {
    final now = DateTime.now();
    if (now.difference(_lastPositionPush).inMilliseconds < 1000) return;
    _pushState();
  }

  void _pushState() {
    _lastPositionPush = DateTime.now();
    final p = player;
    final hasTrack = p.current != null;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (p.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: !hasTrack
            ? AudioProcessingState.idle
            : (p.buffering ? AudioProcessingState.buffering : AudioProcessingState.ready),
        playing: p.playing,
        updatePosition: p.position,
        speed: p.playing ? 1.0 : 0.0,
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
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() => player.pause();

  @override
  Future<void> skipToNext() => player.next();

  @override
  Future<void> skipToPrevious() => player.previous();

  @override
  Future<void> seek(Duration position) => player.seek(position);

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
