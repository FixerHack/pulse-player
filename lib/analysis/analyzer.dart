import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/paths.dart';
import '../core/platform.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import '../download/tools.dart';
import '../core/proc.dart';
import 'dsp.dart';

/// Фоновий аналіз треків через ffmpeg: хвиля, спектр, гучність, BPM, тональність.
/// Аналізує по одному треку, поточний трек — у пріоритеті.
class Analyzer extends ChangeNotifier {
  /// Версія алгоритму: при зміні всі треки переаналізовуються.
  static const version = 3;

  Analyzer(this.library, this.tools, this.settings) {
    library.addListener(_kick);
    settings.addListener(_kick);
  }
  final Library library;
  final ToolsManager tools;
  final Settings settings;

  bool _running = false;
  int? _priority;
  final Set<int> _failed = {};
  int? currentId;

  /// Чи зараз ідуть завантаження: тоді аналізуємо лише трек, що грає.
  bool Function() paused = () => false;

  /// Сповіщає, коли з'явилися нові файли хвилі/спектра (id треку).
  final analyzed = ValueNotifier<int?>(null);

  bool get enabled => settings.analyzeTracks && tools.hasFfmpeg;

  int get pending => library.songs.where((s) => s.analyzedAt == null && !_failed.contains(s.id)).length;

  void prioritize(int id) {
    _priority = id;
    _kick();
  }

  void kick() => _kick();

  void _kick() {
    if (_running || !enabled) return;
    _running = true;
    scheduleMicrotask(_loop);
  }

  Future<void> _loop() async {
    try {
      while (enabled) {
        Song? next;
        final p = _priority == null ? null : library.byId[_priority];
        if (p != null && p.analyzedAt == null && !_failed.contains(p.id)) {
          next = p;
        } else if (!paused()) {
          next = library.songs.where((s) => s.analyzedAt == null && !_failed.contains(s.id)).firstOrNull;
        }
        if (next == null) break;
        currentId = next.id;
        notifyListeners();
        final ok = await _analyze(next);
        if (!ok) _failed.add(next.id);
        // Пауза, щоб не навантажувати диск і процесор безперервно (на телефоні — і не гріти його).
        await Future<void>.delayed(Duration(milliseconds: isAndroid ? 1500 : 200));
      }
    } finally {
      currentId = null;
      _running = false;
      notifyListeners();
    }
  }

  Future<bool> _analyze(Song s) async {
    try {
      final (exe, env) = await Tools.ffmpegCommand();
      final args = [
        '-v', 'error', '-nostdin', //
        if (isAndroid) ...['-threads', '1'],
        '-i', AppPaths.song(s.fileName),
        '-vn', '-ac', '1', '-ar', '$analysisRate', '-f', 'f32le', '-',
      ];
      final wave = AppPaths.waveFile(s.fileHash), spec = AppPaths.specFile(s.fileHash);
      // Увесь важкий шлях (процес, ~10 МБ PCM на трек, розрахунки, запис) — поза UI-потоком.
      final r = await Isolate.run(() => _analyzeFile(exe, args, env, wave, spec));
      if (r == null) return false;
      await library.setAnalysis(s.id, bpm: r.bpm, key: r.key, loudness: r.loudness, durationMs: r.durationMs);
      _waveCache.remove(s.fileHash);
      _specCache.remove(s.fileHash);
      analyzed.value = s.id;
      return true;
    } catch (e) {
      debugPrint('analysis failed for ${s.title}: $e');
      return false;
    }
  }

  // ---------- Кеш для UI ----------

  final Map<String, Uint8List?> _waveCache = {};
  final Map<String, Uint8List?> _specCache = {};

  Uint8List? wave(Song s) => _load(_waveCache, AppPaths.waveFile(s.fileHash), s.fileHash);
  Uint8List? spec(Song s) => _load(_specCache, AppPaths.specFile(s.fileHash), s.fileHash);

  Uint8List? _load(Map<String, Uint8List?> cache, String path, String key) {
    if (cache.containsKey(key) && cache[key] != null) return cache[key];
    final f = File(path);
    if (!f.existsSync()) return null;
    if (cache.length > 64) cache.clear();
    return cache[key] = f.readAsBytesSync();
  }
}

typedef _Analyzed = ({double? bpm, String? key, double? loudness, int durationMs});

Future<_Analyzed?> _analyzeFile(
  String exe,
  List<String> args,
  Map<String, String>? env,
  String waveFile,
  String specFile,
) async {
  final proc = await Process.start(exe, args, environment: env);
  lowerPriority(proc.pid);
  final bb = BytesBuilder(copy: false);
  final outDone = proc.stdout.forEach(bb.add);
  final errDone = proc.stderr.drain<void>();
  final code = await proc.exitCode;
  await outDone;
  await errDone;
  if (code != 0) return null;
  final bytes = bb.takeBytes();
  final pcm = bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
  final r = analyzePcm(pcm);
  await File(waveFile).writeAsBytes(r.wave);
  await File(specFile).writeAsBytes(r.spec);
  return (bpm: r.bpm, key: r.camelot, loudness: r.loudness, durationMs: pcm.length * 1000 ~/ analysisRate);
}
