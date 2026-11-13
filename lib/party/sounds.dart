import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Звук для Soundboard, ефекту чи оголошення.
class PartySound {
  PartySound({required this.id, required this.name, required this.path, required this.builtIn, this.durationMs = 0});
  final String id;
  String name;
  final String path;
  final bool builtIn;
  int durationMs;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'file': p.basename(path), 'ms': durationMs};

  static PartySound fromJson(Map<String, dynamic> j, String dir) => PartySound(
    id: '${j['id']}',
    name: '${j['name']}',
    path: p.join(dir, '${j['file']}'),
    builtIn: false,
    durationMs: (j['ms'] as num?)?.toInt() ?? 0,
  );
}

/// Стандартні ефекти, синтезовані в коді (без чужих семплів і ліцензій).
class BuiltinSounds {
  static const _rate = 44100;
  static const _version = 1;

  static const _defs = <(String, String, double)>[
    ('airhorn', 'Airhorn', 2.2),
    ('siren', 'Сирена', 3.0),
    ('scratch', 'Scratch', 1.1),
    ('riser', 'Riser', 4.0),
    ('boom', 'Boom', 2.5),
    ('laser', 'Лазер', 0.9),
    ('clap', 'Оплески', 3.0),
    ('gong', 'Гонг', 4.0),
    ('rewind', 'Rewind', 1.6),
    ('beep', 'Біп', 0.5),
  ];

  static List<String> get defaultPads => [for (final d in _defs) 'b_${d.$1}', '', ''];

  static List<PartySound> list(String dir) => [
    for (final d in _defs)
      PartySound(
        id: 'b_${d.$1}',
        name: d.$2,
        path: p.join(dir, 'builtin_${d.$1}_v$_version.wav'),
        builtIn: true,
        durationMs: (d.$3 * 1000).round(),
      ),
  ];

  /// Створює відсутні WAV-файли.
  static Future<void> ensure(String dir) async {
    for (final s in list(dir)) {
      final f = File(s.path);
      if (await f.exists()) continue;
      final name = s.id.substring(2);
      final secs = s.durationMs / 1000;
      await f.writeAsBytes(_wav(_synth(name, secs)));
    }
  }

  static Float64List _synth(String name, double secs) {
    final n = (secs * _rate).round();
    final out = Float64List(n);
    final rnd = Random(name.hashCode);
    double env(double t, double a, double r) =>
        t < a ? t / a : (t > secs - r ? max(0.0, (secs - t) / r) : 1.0);
    double saw(double ph) => 2 * (ph - ph.floorToDouble()) - 1;

    switch (name) {
      case 'airhorn':
        // Три «гудки»: зсунуті пилкоподібні хвилі з легким вібрато.
        const blasts = [(0.0, 0.32), (0.4, 0.32), (0.8, 1.35)];
        final ph = List.filled(4, 0.0);
        const freqs = [466.0, 470.5, 932.0, 233.0];
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          var on = 0.0;
          for (final (s, d) in blasts) {
            if (t >= s && t < s + d) on = min(1.0, min((t - s) / 0.015, (s + d - t) / 0.04));
          }
          var v = 0.0;
          for (var k = 0; k < 4; k++) {
            ph[k] += freqs[k] * (1 + 0.004 * sin(2 * pi * 6 * t)) / _rate;
            v += saw(ph[k]) * (k == 2 ? 0.35 : 0.6);
          }
          out[i] = _soft(v * 0.55) * on;
        }
      case 'siren':
        var ph = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          final f = 700 + 500 * sin(2 * pi * 0.9 * t);
          ph += f / _rate;
          out[i] = (sin(2 * pi * ph) * 0.7 + saw(ph) * 0.15) * env(t, 0.05, 0.3);
        }
      case 'scratch':
        // Шум, «протягнутий» туди-сюди: швидка зміна тону й гучності.
        var lp = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          final speed = sin(2 * pi * 4.5 * t).abs();
          final noise = rnd.nextDouble() * 2 - 1;
          lp += (noise - lp) * (0.05 + 0.5 * speed);
          out[i] = lp * 1.6 * speed * env(t, 0.01, 0.1);
        }
      case 'riser':
        var lp = 0.0, ph = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate, x = t / secs;
          lp += ((rnd.nextDouble() * 2 - 1) - lp) * (0.02 + 0.6 * x * x);
          ph += (200 + 1800 * x * x) / _rate;
          out[i] = (lp * 0.8 + sin(2 * pi * ph) * 0.25) * x * env(t, 0.01, 0.05);
        }
      case 'boom':
        var ph = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          ph += (45 + 120 * exp(-t * 18)) / _rate;
          out[i] = _soft(sin(2 * pi * ph) * 1.4) * exp(-t * 1.6) + (t < 0.03 ? (rnd.nextDouble() - 0.5) * (0.03 - t) * 20 : 0);
        }
      case 'laser':
        var ph = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          ph += (2400 * exp(-t * 5) + 150) / _rate;
          out[i] = sin(2 * pi * ph) * 0.6 * exp(-t * 2.5);
        }
      case 'clap':
        // Натовп: багато коротких шумових сплесків у випадкові моменти.
        final claps = [for (var k = 0; k < 140; k++) rnd.nextDouble() * (secs - 0.3)];
        for (final c in claps) {
          final s = (c * _rate).round();
          final g = 0.15 + rnd.nextDouble() * 0.2;
          for (var j = 0; j < 2200 && s + j < n; j++) {
            out[s + j] += (rnd.nextDouble() * 2 - 1) * g * exp(-j / 400);
          }
        }
        for (var i = 0; i < n; i++) {
          out[i] *= env(i / _rate, 0.4, 0.8);
        }
      case 'gong':
        const parts = [(110.0, 1.0), (176.0, 0.6), (267.0, 0.45), (391.0, 0.3), (523.0, 0.2)];
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          var v = 0.0;
          for (final (f, a) in parts) {
            v += sin(2 * pi * f * t * (1 + 0.002 * sin(2 * pi * 3 * t))) * a * exp(-t * (0.7 + f / 900));
          }
          out[i] = v * 0.45 * min(1.0, t / 0.005);
        }
      case 'rewind':
        var lp = 0.0, ph = 0.0;
        for (var i = 0; i < n; i++) {
          final t = i / _rate, x = t / secs;
          ph += (900 - 750 * x) * (1 + 0.5 * sin(2 * pi * 9 * t)) / _rate;
          lp += ((rnd.nextDouble() * 2 - 1) - lp) * 0.15;
          out[i] = (saw(ph) * 0.35 + lp * 0.35) * env(t, 0.02, 0.25);
        }
      case 'beep':
        for (var i = 0; i < n; i++) {
          final t = i / _rate;
          out[i] = sin(2 * pi * 1000 * t) * 0.5 * env(t, 0.005, 0.02);
        }
    }
    // Нормалізація до -1 dBFS.
    var peak = 0.0;
    for (final v in out) {
      if (v.abs() > peak) peak = v.abs();
    }
    if (peak > 0) {
      final g = 0.89 / peak;
      for (var i = 0; i < n; i++) {
        out[i] *= g;
      }
    }
    return out;
  }

  static double _soft(double x) => x / (1 + x.abs());

  /// 16-bit PCM mono WAV.
  static Uint8List _wav(Float64List s) {
    final data = s.length * 2;
    final b = ByteData(44 + data);
    void str(int o, String v) {
      for (var i = 0; i < v.length; i++) {
        b.setUint8(o + i, v.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    b.setUint32(4, 36 + data, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little);
    b.setUint16(22, 1, Endian.little);
    b.setUint32(24, _rate, Endian.little);
    b.setUint32(28, _rate * 2, Endian.little);
    b.setUint16(32, 2, Endian.little);
    b.setUint16(34, 16, Endian.little);
    str(36, 'data');
    b.setUint32(40, data, Endian.little);
    for (var i = 0; i < s.length; i++) {
      b.setInt16(44 + i * 2, (s[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    return b.buffer.asUint8List();
  }
}
