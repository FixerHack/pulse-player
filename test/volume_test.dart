import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/audio/volume.dart';

const _dll = 'build/windows/x64/runner/Release/libmpv-2.dll';

void main() {
  test('крива гучності: монотонна, від тиші до 100 %', () {
    expect(mpvVolumeFor(0), 0);
    expect(mpvVolumeFor(1), closeTo(100, 1e-9));
    var prev = -1.0;
    for (var v = 0.0; v <= 1; v += 0.05) {
      final m = mpvVolumeFor(v);
      expect(m, greaterThan(prev));
      prev = m;
    }
    expect(mpvVolumeFor(1, gainDb: 60), mpvVolumeMax);
    // Перенесення старого налаштування не змінює фактичну гучність (стара амплітуда — v⁶).
    expect(sliderToAmplitude(migrateOldSlider(0.8)), closeTo(pow(0.8, 6), 1e-9));
  });

  // Справжня libmpv грає тон у WAV-файл — вимірюємо, наскільки тихше стало.
  test(
    'фактична гучність mpv збігається з розрахунком',
    () async {
      final tmp = await Directory.systemTemp.createTemp('pulse_vol');
      try {
        final tone = File('${tmp.path}/tone.wav');
        await tone.writeAsBytes(_toneWav());
        final full = await _render(tone.path, '${tmp.path}/full.wav', mpvVolumeFor(1));
        double db(double rms) => 20 * log(rms / full) / ln10;
        final half = await _render(tone.path, '${tmp.path}/half.wav', mpvVolumeFor(0.5));
        final quarter = await _render(tone.path, '${tmp.path}/quarter.wav', mpvVolumeFor(0.25));
        final minus6 = await _render(tone.path, '${tmp.path}/m6.wav', mpvVolumeFor(1, gainDb: -6));
        final old = await _render(tone.path, '${tmp.path}/old.wav', 0.25 * 100);
        expect(db(half), closeTo(-12, 0.3));
        expect(db(quarter), closeTo(-24, 0.5));
        expect(db(minus6), closeTo(-6, 0.2));
        // Саме так звучала половина повзунка раніше.
        expect(db(old), closeTo(-36, 1));
      } finally {
        await tmp.delete(recursive: true);
      }
    },
    skip: Platform.isWindows && File(_dll).existsSync() ? false : 'потрібна зібрана Windows-версія (libmpv)',
  );
}

Uint8List _toneWav() {
  const n = 44100;
  final b = ByteData(44 + n * 2);
  void s(int o, String v) {
    for (var i = 0; i < v.length; i++) {
      b.setUint8(o + i, v.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  b.setUint32(4, 36 + n * 2, Endian.little);
  s(8, 'WAVEfmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, 44100, Endian.little);
  b.setUint32(28, 88200, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  s(36, 'data');
  b.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    b.setInt16(44 + i * 2, (sin(2 * pi * 440 * i / 44100) * 20000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

Future<double> _render(String input, String output, double volume) async {
  final lib = DynamicLibrary.open(File(_dll).absolute.path);
  final create = lib.lookupFunction<Pointer Function(), Pointer Function()>('mpv_create');
  final init = lib.lookupFunction<Int32 Function(Pointer), int Function(Pointer)>('mpv_initialize');
  final setOpt = lib
      .lookupFunction<
        Int32 Function(Pointer, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer, Pointer<Utf8>, Pointer<Utf8>)
      >('mpv_set_option_string');
  final command = lib
      .lookupFunction<
        Int32 Function(Pointer, Pointer<Pointer<Utf8>>),
        int Function(Pointer, Pointer<Pointer<Utf8>>)
      >('mpv_command');
  final wait = lib
      .lookupFunction<Pointer<Int32> Function(Pointer, Double), Pointer<Int32> Function(Pointer, double)>(
        'mpv_wait_event',
      );
  final destroy = lib.lookupFunction<Void Function(Pointer), void Function(Pointer)>('mpv_terminate_destroy');
  final h = create();
  void opt(String k, String v) => expect(setOpt(h, k.toNativeUtf8(), v.toNativeUtf8()), 0, reason: k);
  opt('ao', 'pcm');
  opt('ao-pcm-file', output);
  opt('audio-format', 's16');
  opt('vid', 'no');
  opt('volume-max', '200');
  opt('volume', '$volume');
  expect(init(h), 0);
  final args = calloc<Pointer<Utf8>>(3);
  args[0] = 'loadfile'.toNativeUtf8();
  args[1] = input.toNativeUtf8();
  expect(command(h, args), 0);
  final end = DateTime.now().add(const Duration(seconds: 15));
  while (DateTime.now().isBefore(end)) {
    if (wait(h, 0.5).value == 7) break; // MPV_EVENT_END_FILE
  }
  destroy(h);
  final d = ByteData.sublistView(await File(output).readAsBytes(), 1000);
  var sum = 0.0;
  final n = d.lengthInBytes ~/ 2;
  for (var i = 0; i < n; i++) {
    final v = d.getInt16(i * 2, Endian.little);
    sum += v * v;
  }
  return sqrt(sum / n);
}
