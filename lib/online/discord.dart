import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../audio/player_engine.dart';
import '../core/settings.dart';
import '../data/library.dart';

/// Discord Rich Presence («Слухає …») через локальний IPC-канал Discord.
/// Потрібен Application ID з https://discord.com/developers/applications.
class DiscordPresence {
  DiscordPresence(this.player, this.settings);
  final PlayerEngine player;
  final Settings settings;

  RandomAccessFile? _pipe;
  bool _connecting = false;
  String _lastKey = '';
  Timer? _debounce;
  DateTime _lastAttempt = DateTime(0);

  /// Статус для налаштувань.
  final status = ValueNotifier<String>('Вимкнено');

  void init() {
    player.addListener(_schedule);
    settings.addListener(_schedule);
    _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _update);
  }

  Future<void> _update() async {
    final appId = settings.discordAppId.trim();
    if (!settings.discordEnabled || appId.isEmpty) {
      status.value = appId.isEmpty && settings.discordEnabled ? 'Вкажіть Application ID' : 'Вимкнено';
      await _close();
      return;
    }
    final s = player.current;
    final key = '${s?.id}|${player.playing}|${player.position.inSeconds ~/ 15}';
    if (key == _lastKey && _pipe != null) return;
    if (!await _ensureConnected(appId)) return;
    _lastKey = key;
    Map<String, dynamic>? activity;
    if (s != null && player.playing) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final start = now - player.position.inMilliseconds;
      final dur = player.duration.inMilliseconds > 0 ? player.duration.inMilliseconds : s.durationMs;
      activity = {
        'type': 2, // Listening
        'details': _clip(s.title),
        'state': _clip(displayArtist(s)),
        'timestamps': {'start': start, if (dur > 0) 'end': start + dur},
        'assets': {'large_text': _clip(s.album.isEmpty ? 'Pulse' : s.album)},
      };
    }
    await _send(1, {
      'cmd': 'SET_ACTIVITY',
      'args': {'pid': pid, 'activity': ?activity},
      'nonce': '${Random().nextInt(1 << 32)}',
    });
  }

  static String _clip(String s) => s.length < 2 ? '$s  ' : (s.length > 120 ? '${s.substring(0, 117)}…' : s);

  Future<bool> _ensureConnected(String appId) async {
    if (_pipe != null) return true;
    if (_connecting) return false;
    if (DateTime.now().difference(_lastAttempt).inSeconds < 20) return false;
    _connecting = true;
    _lastAttempt = DateTime.now();
    try {
      for (var i = 0; i < 10; i++) {
        try {
          _pipe = await File('\\\\.\\pipe\\discord-ipc-$i').open(mode: FileMode.append);
          break;
        } catch (_) {}
      }
      if (_pipe == null) {
        status.value = 'Discord не запущено';
        return false;
      }
      await _send(0, {'v': 1, 'client_id': appId});
      // Читаємо відповідь READY (або помилку).
      final reply = await _read();
      if (reply == null || reply['evt'] != 'READY') {
        status.value = 'Discord відхилив підключення (перевірте ID)';
        await _close();
        return false;
      }
      status.value = 'Підключено';
      return true;
    } catch (e) {
      debugPrint('discord connect failed: $e');
      status.value = 'Помилка підключення';
      await _close();
      return false;
    } finally {
      _connecting = false;
    }
  }

  Future<void> _send(int op, Map<String, dynamic> payload) async {
    final p = _pipe;
    if (p == null) return;
    try {
      final body = utf8.encode(jsonEncode(payload));
      final header = ByteData(8)
        ..setInt32(0, op, Endian.little)
        ..setInt32(4, body.length, Endian.little);
      await p.writeFrom(header.buffer.asUint8List());
      await p.writeFrom(body);
      await p.flush();
      if (op == 1) await _read(); // відповідь на команду
    } catch (e) {
      debugPrint('discord send failed: $e');
      await _close();
    }
  }

  Future<Map<String, dynamic>?> _read() async {
    final p = _pipe;
    if (p == null) return null;
    final header = await p.read(8).timeout(const Duration(seconds: 5));
    if (header.length < 8) return null;
    final len = ByteData.sublistView(header).getInt32(4, Endian.little);
    final body = await p.read(len).timeout(const Duration(seconds: 5));
    return jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
  }

  Future<void> _close() async {
    final p = _pipe;
    _pipe = null;
    _lastKey = '';
    try {
      await p?.close();
    } catch (_) {}
  }
}
