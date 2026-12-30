import 'dart:math';

/// Найбільше значення властивості `volume` у mpv (понад 100 — підсилення тихих треків).
const mpvVolumeMax = 200.0;

/// Амплітуда (0..1) для положення повзунка: квадратична крива.
/// 50 % ≈ −12 dB, 25 % ≈ −24 dB, 10 % ≈ −40 dB — увесь повзунок «живий».
double sliderToAmplitude(double slider) => pow(slider.clamp(0.0, 1.0), 2).toDouble();

double dbToAmplitude(double db) => pow(10, db / 20).toDouble();

/// Значення `volume` для mpv за бажаною амплітудою.
///
/// mpv сам підносить своє значення до куба (gain = (volume / 100)³), тому тут потрібен
/// кубічний корінь. Без нього криві перемножуються і вже на половині повзунка майже тиша,
/// а поправки в dB діють утричі сильніше.
double amplitudeToMpv(double amplitude) =>
    amplitude <= 0 ? 0 : (pow(amplitude, 1 / 3) * 100).clamp(0.0, mpvVolumeMax).toDouble();

/// Повзунок + поправка в dB (+ додатковий множник, напр. фейд) → значення для mpv.
double mpvVolumeFor(double slider, {double gainDb = 0, double factor = 1}) =>
    amplitudeToMpv(sliderToAmplitude(slider) * dbToAmplitude(gainDb) * factor);

/// Перенесення старого повзунка (до 0.6.0 гучність падала як v⁶) — на слух лишається так само.
double migrateOldSlider(double old) => pow(old.clamp(0.0, 1.0), 3).toDouble();
