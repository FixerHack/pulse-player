import 'dart:math';
import 'dart:typed_data';

/// Чиста математика аналізу (виконується в ізоляті).
///
/// Вхід: моно PCM float32, 11025 Гц.
const analysisRate = 11025;

/// Кількість стовпчиків хвильової форми.
const waveBins = 400;

/// Візуалізатор: смуг і кадрів на секунду.
const specBands = 24;
const specFps = 20;

class AnalysisResult {
  AnalysisResult({
    required this.wave,
    required this.spec,
    required this.loudness,
    required this.bpm,
    required this.camelot,
  });
  final Uint8List wave;
  final Uint8List spec;
  final double? loudness;
  final double? bpm;
  final String? camelot;
}

AnalysisResult analyzePcm(Float32List x) {
  return AnalysisResult(
    wave: _waveform(x),
    spec: _spectrogram(x),
    loudness: _loudness(x),
    bpm: _bpm(x),
    camelot: _key(x),
  );
}

// ---------------- Хвильова форма ----------------

Uint8List _waveform(Float32List x) {
  final out = Uint8List(waveBins);
  if (x.isEmpty) return out;
  final per = x.length / waveBins;
  double maxRms = 1e-9;
  final rms = Float64List(waveBins);
  for (var b = 0; b < waveBins; b++) {
    final s = (b * per).floor(), e = min(x.length, ((b + 1) * per).floor());
    double acc = 0;
    for (var i = s; i < e; i++) {
      acc += x[i] * x[i];
    }
    rms[b] = e > s ? sqrt(acc / (e - s)) : 0;
    if (rms[b] > maxRms) maxRms = rms[b];
  }
  for (var b = 0; b < waveBins; b++) {
    // Трохи стискаємо динаміку, щоб тихі місця теж було видно.
    out[b] = (pow(rms[b] / maxRms, 0.7) * 255).round().clamp(0, 255);
  }
  return out;
}

// ---------------- Гучність ----------------

/// Наближена інтегрована гучність (як LUFS, але без K-фільтра): блоки 400 мс,
/// абсолютний поріг -70 dB і відносний -10 dB.
double? _loudness(Float32List x) {
  const block = analysisRate * 4 ~/ 10;
  final levels = <double>[];
  for (var s = 0; s + block <= x.length; s += block ~/ 4) {
    double acc = 0;
    for (var i = s; i < s + block; i++) {
      acc += x[i] * x[i];
    }
    final ms = acc / block;
    if (ms > 0) levels.add(ms);
  }
  double gated(double thresholdDb) {
    final t = pow(10, thresholdDb / 10);
    final kept = levels.where((l) => l > t).toList();
    if (kept.isEmpty) return -70;
    return 10 * log(kept.reduce((a, b) => a + b) / kept.length) / ln10;
  }

  if (levels.isEmpty) return null;
  final abs = gated(-70);
  return gated(abs - 10);
}

// ---------------- FFT ----------------

void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * pi / len;
    final wr = cos(ang), wi = sin(ang);
    for (var i = 0; i < n; i += len) {
      double cr = 1, ci = 0;
      for (var k = 0; k < len ~/ 2; k++) {
        final a = i + k, b = a + len ~/ 2;
        final tr = re[b] * cr - im[b] * ci;
        final ti = re[b] * ci + im[b] * cr;
        re[b] = re[a] - tr;
        im[b] = im[a] - ti;
        re[a] += tr;
        im[a] += ti;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}

Float64List _hann(int n) =>
    Float64List.fromList(List.generate(n, (i) => 0.5 - 0.5 * cos(2 * pi * i / (n - 1))));

// ---------------- Спектр для візуалізатора ----------------

/// Формат: specBands байтів на кадр, specFps кадрів на секунду.
Uint8List _spectrogram(Float32List x) {
  const n = 1024;
  const hop = analysisRate ~/ specFps;
  final frames = max(0, (x.length - n) ~/ hop + 1);
  final out = Uint8List(frames * specBands);
  final win = _hann(n);
  final re = Float64List(n), im = Float64List(n);
  // Логарифмічні межі смуг 40 Гц .. 5000 Гц.
  final edges = List<int>.generate(specBands + 1, (b) {
    final f = 40 * pow(5000 / 40, b / specBands);
    return (f * n / analysisRate).round().clamp(1, n ~/ 2);
  });
  final raw = Float64List(frames * specBands);
  for (var f = 0; f < frames; f++) {
    final s = f * hop;
    for (var i = 0; i < n; i++) {
      re[i] = x[s + i] * win[i];
      im[i] = 0;
    }
    _fft(re, im);
    for (var b = 0; b < specBands; b++) {
      final lo = edges[b], hi = max(edges[b] + 1, edges[b + 1]);
      double acc = 0;
      for (var k = lo; k < hi; k++) {
        acc += sqrt(re[k] * re[k] + im[k] * im[k]);
      }
      // Рівень смуги в dB.
      raw[f * specBands + b] = 20 * log(1e-9 + acc / (hi - lo)) / ln10;
    }
  }
  // Кожну смугу нормуємо відносно її власного «піку» (97-й перцентиль) у діапазоні 30 dB —
  // інакше баси домінують, а високі частоти майже не видно.
  const range = 30.0;
  if (frames == 0) return out;
  final band = Float64List(frames);
  final tops = Float64List(specBands);
  for (var b = 0; b < specBands; b++) {
    for (var f = 0; f < frames; f++) {
      band[f] = raw[f * specBands + b];
    }
    final sorted = Float64List.fromList(band)..sort();
    tops[b] = sorted[(frames * 0.97).floor().clamp(0, frames - 1)];
  }
  // Смуга не нормується вище, ніж на 24 dB нижче за найгучнішу — щоб шум у «порожніх» смугах не роздувався.
  final globalTop = tops.reduce(max);
  for (var b = 0; b < specBands; b++) {
    for (var f = 0; f < frames; f++) {
      band[f] = raw[f * specBands + b];
    }
    final top = max(tops[b], globalTop - 24);
    for (var f = 0; f < frames; f++) {
      final v = ((band[f] - (top - range)) / range).clamp(0.0, 1.0);
      out[f * specBands + b] = (v * 255).round();
    }
  }
  return out;
}

// ---------------- BPM ----------------

double? _bpm(Float32List x) {
  // Огинаюча енергії зі швидкістю 100 кадрів/с і її позитивна похідна (onset).
  const hop = analysisRate ~/ 100;
  final frames = x.length ~/ hop;
  if (frames < 1000) return null; // менше 10 секунд
  final env = Float64List(frames);
  for (var f = 0; f < frames; f++) {
    double acc = 0;
    for (var i = f * hop; i < (f + 1) * hop; i++) {
      acc += x[i] * x[i];
    }
    env[f] = log(1e-9 + acc);
  }
  final onset = Float64List(frames);
  for (var f = 1; f < frames; f++) {
    onset[f] = max(0, env[f] - env[f - 1]);
  }
  final mean = onset.reduce((a, b) => a + b) / frames;
  for (var f = 0; f < frames; f++) {
    onset[f] -= mean;
  }
  // Автокореляція для темпу 60..200 BPM, з легкою перевагою ~120 BPM.
  const minLag = 30, maxLag = 100;
  final ac = Float64List(maxLag + 2);
  for (var lag = minLag - 1; lag <= maxLag + 1; lag++) {
    double acc = 0;
    for (var f = lag; f < frames; f++) {
      acc += onset[f] * onset[f - lag];
    }
    ac[lag] = acc;
  }
  var best = minLag;
  double bestScore = double.negativeInfinity;
  for (var lag = minLag; lag <= maxLag; lag++) {
    final bpm = 6000 / lag;
    final w = exp(-0.5 * pow(log(bpm / 120) / ln2 / 1.0, 2));
    final score = ac[lag] * w;
    if (score > bestScore) {
      bestScore = score;
      best = lag;
    }
  }
  if (bestScore <= 0) return null;
  // Параболічне уточнення піку.
  final y0 = ac[best - 1], y1 = ac[best], y2 = ac[best + 1];
  final denom = y0 - 2 * y1 + y2;
  final shift = denom.abs() > 1e-12 ? 0.5 * (y0 - y2) / denom : 0.0;
  var bpm = 6000 / (best + shift.clamp(-0.5, 0.5));
  while (bpm < 70) {
    bpm *= 2;
  }
  while (bpm > 180) {
    bpm /= 2;
  }
  return (bpm * 10).round() / 10;
}

// ---------------- Тональність ----------------

const _major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
const _minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];

/// Camelot для мажору/мінору за тонікою (0 = C).
const _camelotMajor = ['8B', '3B', '10B', '5B', '12B', '7B', '2B', '9B', '4B', '11B', '6B', '1B'];
const _camelotMinor = ['5A', '12A', '7A', '2A', '9A', '4A', '11A', '6A', '1A', '8A', '3A', '10A'];

String? _key(Float32List x) {
  const n = 4096;
  const hop = n * 2;
  if (x.length < n * 4) return null;
  final win = _hann(n);
  final re = Float64List(n), im = Float64List(n);
  final chroma = Float64List(12);
  // Відповідність бін → нота (лише 65..2000 Гц).
  final pc = List<int>.filled(n ~/ 2, -1);
  for (var k = 1; k < n ~/ 2; k++) {
    final f = k * analysisRate / n;
    if (f < 65 || f > 2000) continue;
    final midi = 69 + 12 * log(f / 440) / ln2;
    pc[k] = midi.round() % 12;
  }
  for (var s = 0; s + n <= x.length; s += hop) {
    for (var i = 0; i < n; i++) {
      re[i] = x[s + i] * win[i];
      im[i] = 0;
    }
    _fft(re, im);
    for (var k = 1; k < n ~/ 2; k++) {
      if (pc[k] < 0) continue;
      chroma[pc[k]] += sqrt(re[k] * re[k] + im[k] * im[k]);
    }
  }
  double corr(List<double> profile, int tonic) {
    double mx = 0, my = 0;
    for (var i = 0; i < 12; i++) {
      mx += chroma[i];
      my += profile[i];
    }
    mx /= 12;
    my /= 12;
    double num = 0, dx = 0, dy = 0;
    for (var i = 0; i < 12; i++) {
      final a = chroma[(i + tonic) % 12] - mx, b = profile[i] - my;
      num += a * b;
      dx += a * a;
      dy += b * b;
    }
    return dx == 0 ? 0 : num / sqrt(dx * dy);
  }

  var best = '';
  double bestR = -2;
  for (var t = 0; t < 12; t++) {
    final ma = corr(_major, t), mi = corr(_minor, t);
    if (ma > bestR) {
      bestR = ma;
      best = _camelotMajor[t];
    }
    if (mi > bestR) {
      bestR = mi;
      best = _camelotMinor[t];
    }
  }
  return bestR > 0.3 ? best : null;
}

/// "8A" → "Am" для відображення.
String camelotToName(String camelot) {
  const names = {
    '1A': 'A♭m',
    '2A': 'E♭m',
    '3A': 'B♭m',
    '4A': 'Fm',
    '5A': 'Cm',
    '6A': 'Gm',
    '7A': 'Dm',
    '8A': 'Am',
    '9A': 'Em',
    '10A': 'Bm',
    '11A': 'F♯m',
    '12A': 'D♭m',
    '1B': 'B',
    '2B': 'F♯',
    '3B': 'D♭',
    '4B': 'A♭',
    '5B': 'E♭',
    '6B': 'B♭',
    '7B': 'F',
    '8B': 'C',
    '9B': 'G',
    '10B': 'D',
    '11B': 'A',
    '12B': 'E',
  };
  return names[camelot] ?? camelot;
}
