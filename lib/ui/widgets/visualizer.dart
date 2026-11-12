import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../analysis/dsp.dart';
import '../../services.dart';

/// Візуалізатор зі спектра, який аналізатор розрахував заздалегідь.
/// Синхронізується з позицією відтворення й плавно інтерполюється (60 fps).
class Visualizer extends StatefulWidget {
  const Visualizer({super.key, required this.spec, required this.color, this.height = 64});
  final Uint8List spec;
  final Color color;
  final double height;

  @override
  State<Visualizer> createState() => _VisualizerState();
}

class _VisualizerState extends State<Visualizer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _levels = List<double>.filled(specBands, 0);
  Duration _lastPos = Duration.zero;
  DateTime _lastPosAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    app.player.positionNotifier.addListener(_onPos);
  }

  @override
  void dispose() {
    app.player.positionNotifier.removeListener(_onPos);
    _ticker.dispose();
    super.dispose();
  }

  void _onPos() {
    _lastPos = app.player.positionNotifier.value;
    _lastPosAt = DateTime.now();
  }

  void _tick(Duration _) {
    final playing = app.player.playing;
    final est = playing ? _lastPos + DateTime.now().difference(_lastPosAt) : _lastPos;
    final frames = widget.spec.length ~/ specBands;
    final t = est.inMilliseconds / 1000 * specFps;
    final int f0 = t.floor().clamp(0, max(0, frames - 1));
    final int f1 = min(f0 + 1, max(0, frames - 1));
    final a = t - t.floor();
    var changed = false;
    for (var b = 0; b < specBands; b++) {
      double target = 0;
      if (playing && frames > 0) {
        final v0 = widget.spec[f0 * specBands + b], v1 = widget.spec[f1 * specBands + b];
        // Підсилюємо контраст: тихі смуги майже зникають, гучні «стрибають».
        target = pow(((v0 + (v1 - v0) * a) / 255).clamp(0.0, 1.0), 1.4).toDouble();
      }
      final cur = _levels[b];
      // Швидко вгору, повільно вниз — як у справжніх аналізаторах.
      final next = target > cur ? cur + (target - cur) * 0.55 : cur + (target - cur) * 0.12;
      if ((next - cur).abs() > 0.001) changed = true;
      _levels[b] = next;
    }
    if (changed) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(double.infinity, widget.height),
      painter: _BarsPainter(_levels, widget.color),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.levels, this.color);
  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Дзеркальні смуги від центру: низькі частоти посередині.
    final n = levels.length * 2;
    final slot = size.width / n;
    final w = max(2.0, slot * 0.55);
    final paint = Paint();
    for (var i = 0; i < n; i++) {
      final band = i < levels.length ? levels.length - 1 - i : i - levels.length;
      final v = levels[band];
      final h = max(3.0, v * size.height);
      final x = slot * i + slot / 2;
      paint.color = color.withValues(alpha: 0.35 + 0.65 * v);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x - w / 2, size.height - h, w, h), Radius.circular(w / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => true;
}
