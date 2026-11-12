import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../audio/player_engine.dart';
import '../core/paths.dart';
import '../core/settings.dart';
import 'theme.dart';

/// Обчислює акцентний колір з обкладинки поточного треку.
class AccentController extends ChangeNotifier {
  AccentController(this.player, this.settings) {
    player.addListener(_update);
    settings.addListener(_update);
  }
  final PlayerEngine player;
  final Settings settings;

  Color color = defaultAccent;
  String? _lastCover = '';
  final Map<String, Color> _cache = {};

  Future<void> _update() async {
    final cover = settings.accentFromCover ? player.current?.coverFile : null;
    if (cover == _lastCover) return;
    _lastCover = cover;
    if (cover == null) {
      _set(defaultAccent);
      return;
    }
    final cached = _cache[cover];
    if (cached != null) {
      _set(cached);
      return;
    }
    final c = await extractAccent(AppPaths.cover(cover)!);
    _cache[cover] = c ?? defaultAccent;
    if (_lastCover == cover) _set(c ?? defaultAccent);
  }

  void _set(Color c) {
    if (c == color) return;
    color = c;
    notifyListeners();
  }
}

/// Шукає «найживіший» колір зображення й робить його читабельним на темному фоні.
Future<Color?> extractAccent(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32, targetHeight: 32);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    if (data == null) return null;

    // Гістограма по 12 відтінках, вага = насиченість * яскравість.
    final buckets = List.generate(12, (_) => <double>[0, 0, 0, 0]); // weight, r, g, b
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      final r = data.getUint8(i), g = data.getUint8(i + 1), b = data.getUint8(i + 2);
      final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
      if (hsv.saturation < 0.2 || hsv.value < 0.2) continue;
      final w = hsv.saturation * hsv.value;
      final bucket = buckets[(hsv.hue / 30).floor() % 12];
      bucket[0] += w;
      bucket[1] += r * w;
      bucket[2] += g * w;
      bucket[3] += b * w;
    }
    buckets.sort((a, b) => b[0].compareTo(a[0]));
    final best = buckets.first;
    Color c;
    if (best[0] < 3) {
      // Чорно-біла обкладинка: сірий акцент зливався б з білим текстом і іконками,
      // тож лишаємо фірмовий колір.
      return null;
    }
    c = Color.fromARGB(
      255,
      (best[1] / best[0]).round(),
      (best[2] / best[0]).round(),
      (best[3] / best[0]).round(),
    );
    final h = HSLColor.fromColor(c);
    return h
        .withSaturation(h.saturation.clamp(0.45, 0.85))
        .withLightness(h.lightness.clamp(0.58, 0.72))
        .toColor();
  } catch (_) {
    return null;
  }
}
