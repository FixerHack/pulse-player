import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../services.dart';
import '../theme.dart';

/// Смуга прогресу у вигляді хвильової форми треку (після аналізу).
/// Клік/перетягування — перемотування, наведення — підказка з часом.
class WaveSeekBar extends StatefulWidget {
  const WaveSeekBar({super.key, required this.wave, required this.height});
  final Uint8List wave;
  final double height;

  @override
  State<WaveSeekBar> createState() => _WaveSeekBarState();
}

class _WaveSeekBarState extends State<WaveSeekBar> {
  double? _hover;
  double? _drag;

  int get _totalMs {
    final p = app.player;
    return p.duration.inMilliseconds > 0 ? p.duration.inMilliseconds : (p.current?.durationMs ?? 0);
  }

  void _seek(double f) {
    final total = _totalMs;
    if (total > 0) app.player.seek(Duration(milliseconds: (f * total).round()));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return LayoutBuilder(
      builder: (context, cons) {
        final w = cons.maxWidth;
        double frac(Offset o) => (o.dx / w).clamp(0.0, 1.0);
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (e) => setState(() => _hover = frac(e.localPosition)),
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _seek(frac(d.localPosition)),
            onHorizontalDragStart: (d) => setState(() => _drag = frac(d.localPosition)),
            onHorizontalDragUpdate: (d) => setState(() => _drag = frac(d.localPosition)),
            onHorizontalDragEnd: (_) {
              if (_drag != null) _seek(_drag!);
              setState(() => _drag = null);
            },
            child: ValueListenableBuilder<Duration>(
              valueListenable: app.player.positionNotifier,
              builder: (context, pos, _) {
                final total = _totalMs;
                final progress = _drag ?? (total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0);
                final p = app.player;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        size: Size(w, widget.height),
                        painter: _WavePainter(
                          wave: widget.wave,
                          // Округлюємо до стовпчика: частіше перемальовувати немає сенсу.
                          progress: (progress * w / 3).round() * 3 / w,
                          hover: _hover,
                          played: c.accent,
                          rest: c.text3.withValues(alpha: 0.45),
                          hoverColor: c.text2,
                          abA: p.abA == null || total == 0 ? null : p.abA!.inMilliseconds / total,
                          abB: p.abB == null || total == 0 ? null : p.abB!.inMilliseconds / total,
                          abColor: c.text,
                        ),
                      ),
                    ),
                    if (_hover != null && total > 0)
                      Positioned(
                        left: (_hover! * w - 22).clamp(0.0, w - 44),
                        top: -22,
                        child: IgnorePointer(
                          child: Container(
                            width: 44,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            decoration: BoxDecoration(
                              color: c.surface2,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              formatMs((_hover! * total).round()),
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 10.5, color: c.text),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.wave,
    required this.progress,
    required this.hover,
    required this.played,
    required this.rest,
    required this.hoverColor,
    required this.abA,
    required this.abB,
    required this.abColor,
  });
  final Uint8List wave;
  final double progress;
  final double? hover;
  final Color played, rest, hoverColor, abColor;
  final double? abA, abB;

  @override
  void paint(Canvas canvas, Size size) {
    const barW = 2.0, gap = 1.0;
    final bars = (size.width / (barW + gap)).floor();
    if (bars <= 0 || wave.isEmpty) return;
    final mid = size.height / 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    if (abA != null && abB != null) {
      canvas.drawRect(
        Rect.fromLTRB(abA! * size.width, 0, abB! * size.width, size.height),
        Paint()..color = abColor.withValues(alpha: 0.08),
      );
    }
    for (var i = 0; i < bars; i++) {
      // Беремо максимум із відповідного діапазону хвилі.
      final s = i * wave.length ~/ bars, e = ((i + 1) * wave.length ~/ bars).clamp(s + 1, wave.length);
      var v = 0;
      for (var k = s; k < e; k++) {
        if (wave[k] > v) v = wave[k];
      }
      final h = (v / 255 * (size.height - 2)).clamp(2.0, size.height);
      final x = i * (barW + gap) + barW / 2;
      final f = x / size.width;
      paint.color = f <= progress
          ? played
          : (hover != null && f <= hover! ? Color.lerp(rest, hoverColor, 0.5)! : rest);
      paint.strokeWidth = barW;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
    final marker = Paint()
      ..color = abColor
      ..strokeWidth = 1.5;
    for (final m in [abA, abB]) {
      if (m == null) continue;
      canvas.drawLine(Offset(m * size.width, 0), Offset(m * size.width, size.height), marker);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.progress != progress ||
      o.hover != hover ||
      o.wave != wave ||
      o.played != played ||
      o.abA != abA ||
      o.abB != abB ||
      o.rest != rest;
}
