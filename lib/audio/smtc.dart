import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/paths.dart';
import '../data/library.dart';
import 'player_engine.dart';

/// Системна панель Windows «Зараз відтворюється» + апаратні медіа-клавіші.
/// Нативна частина: windows/runner/smtc.cpp.
class Smtc {
  Smtc(this.player);
  final PlayerEngine player;
  static const _ch = MethodChannel('pulse/smtc');

  int? _lastSongId;
  bool? _lastPlaying;
  DateTime _lastTimeline = DateTime(0);

  void init() {
    if (!Platform.isWindows) return;
    _ch.setMethodCallHandler((call) async {
      if (call.method != 'button') return;
      switch (call.arguments as String) {
        case 'play':
          await player.play();
        case 'pause':
          await player.pause();
        case 'toggle':
          await player.playPause();
        case 'next':
          await player.next();
        case 'previous':
          await player.previous();
        case 'stop':
          await player.pause();
      }
    });
    player.addListener(_sync);
    player.positionNotifier.addListener(_syncTimeline);
    _sync();
  }

  Future<void> _sync() async {
    final s = player.current;
    try {
      if (s?.id != _lastSongId) {
        _lastSongId = s?.id;
        if (s == null) {
          await _ch.invokeMethod('clear');
        } else {
          final cover = AppPaths.cover(s.coverFile);
          await _ch.invokeMethod('update', {
            'title': s.title,
            'artist': displayArtist(s),
            'album': s.album,
            'cover': cover != null && File(cover).existsSync() ? cover : null,
          });
        }
        _lastPlaying = null;
        _lastTimeline = DateTime(0);
      }
      if (s != null) {
        if (player.playing != _lastPlaying) {
          _lastPlaying = player.playing;
          await _ch.invokeMethod('state', {'playing': player.playing});
          _syncTimeline(force: true);
        }
        await _ch.invokeMethod('buttons', {'next': player.hasNext, 'previous': true});
      }
    } on MissingPluginException {
      // Нативна частина недоступна — працюємо без SMTC.
    } catch (_) {}
  }

  void _syncTimeline({bool force = false}) {
    if (player.current == null) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastTimeline).inSeconds < 5) return;
    _lastTimeline = now;
    _ch
        .invokeMethod('timeline', {
          'position': player.position.inMilliseconds,
          'duration': player.duration.inMilliseconds,
        })
        .catchError((_) => null);
  }
}
