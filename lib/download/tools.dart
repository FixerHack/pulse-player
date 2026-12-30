import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/log.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import '../core/settings.dart';

/// Завантажує й оновлює зовнішні інструменти: yt-dlp та ffmpeg.
class ToolsManager extends ChangeNotifier {
  ToolsManager(this.settings);
  final Settings settings;

  static const _ytDlpUrl = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe';
  static const _ffmpegUrl =
      'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip';

  /// Повідомлення про поточну дію ("Завантаження ffmpeg… 45%").
  String? status;
  double? progress;

  bool get hasYtDlp => Tools.hasYtDlp;
  bool get hasFfmpeg => Tools.hasFfmpeg;

  Future<void>? _ytDlpJob;
  Future<void>? _ffmpegJob;

  Future<void> ensureYtDlp() async {
    if (isAndroid) {
      // На Android yt-dlp вбудований (youtubedl-android) — лише розпакувати при першому запуску.
      // Стан показується окремо (Tools.androidState), тож кнопки не блокуються.
      if (await Tools.ensureAndroid()) _maybeUpdateYtDlp();
      notifyListeners();
      return;
    }
    if (!hasYtDlp) {
      await (_ytDlpJob ??= _download(
        _ytDlpUrl,
        AppPaths.ytDlp(),
        'yt-dlp',
      ).whenComplete(() => _ytDlpJob = null));
      settings.update((s) => s.ytDlpUpdatedAt = DateTime.now());
    } else {
      _maybeUpdateYtDlp();
    }
    // Без JavaScript-рушія YouTube віддає не всі формати й частина завантажень падає.
    await ensureJsRuntime();
  }

  static const _denoUrl =
      'https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip';
  Future<void>? _denoJob;

  /// Deno для yt-dlp (Windows). Помилка не критична — yt-dlp працюватиме без нього, але гірше.
  Future<void> ensureJsRuntime() async {
    if (isAndroid || Tools.hasJsRuntime) return;
    try {
      await (_denoJob ??=
          () async {
            final zip = p.join(AppPaths.temp.path, 'deno.zip');
            await _download(_denoUrl, zip, 'Deno (JavaScript для YouTube)');
            _setStatus('Розпакування Deno…', null);
            await compute(_extractOne, [zip, AppPaths.bin.path, 'deno.exe']);
            await File(zip).delete();
            AppLog.i('tools', 'Deno встановлено');
          }().whenComplete(() {
            _denoJob = null;
            _setStatus(null, null);
          }));
    } catch (e) {
      AppLog.w('tools', 'Не вдалося встановити Deno: $e');
    }
  }

  /// Розпаковує під тимчасовою назвою: якщо Pulse закриють посеред розпакування,
  /// обірваний exe не вважатиметься встановленим.
  static void _extractTo(ArchiveFile f, String dest) {
    final out = OutputFileStream('$dest.part');
    f.writeContent(out);
    out.closeSync();
    File('$dest.part').renameSync(dest);
  }

  static void _extractOne(List<String> a) {
    final input = InputFileStream(a[0]);
    try {
      for (final f in ZipDecoder().decodeStream(input).files) {
        if (f.isFile && p.basename(f.name).toLowerCase() == a[2]) {
          _extractTo(f, p.join(a[1], a[2]));
        }
      }
    } finally {
      input.closeSync();
    }
  }

  Future<void> ensureFfmpeg() async {
    if (isAndroid) {
      await Tools.ensureAndroid();
      notifyListeners();
      return;
    }
    if (hasFfmpeg) return;
    await (_ffmpegJob ??= _installFfmpeg().whenComplete(() => _ffmpegJob = null));
  }

  /// Сайти часто змінюються, тому yt-dlp оновлюємо раз на добу.
  void _maybeUpdateYtDlp() {
    final last = settings.ytDlpUpdatedAt;
    if (last != null && DateTime.now().difference(last).inHours < 24) return;
    settings.update((s) => s.ytDlpUpdatedAt = DateTime.now());
    Tools.updateYtDlp()
        .then((_) {
          debugPrint('yt-dlp updated');
        })
        .catchError((e) {
          debugPrint('yt-dlp update failed: $e');
        });
  }

  Future<void> updateYtDlpNow() async {
    if (!hasYtDlp && !isAndroid) return ensureYtDlp();
    _setStatus('Оновлення yt-dlp…', null);
    try {
      await Tools.updateYtDlp();
      settings.update((s) => s.ytDlpUpdatedAt = DateTime.now());
    } finally {
      _setStatus(null, null);
    }
  }

  Future<void> _installFfmpeg() async {
    final zip = p.join(AppPaths.temp.path, 'ffmpeg.zip');
    await _download(_ffmpegUrl, zip, 'ffmpeg');
    _setStatus('Розпакування ffmpeg…', null);
    try {
      await compute(_extractFfmpeg, [zip, AppPaths.bin.path]);
    } finally {
      try {
        await File(zip).delete();
      } catch (_) {}
      _setStatus(null, null);
    }
  }

  static void _extractFfmpeg(List<String> args) {
    final input = InputFileStream(args[0]);
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final f in archive.files) {
        final name = p.basename(f.name).toLowerCase();
        if (f.isFile && (name == 'ffmpeg.exe' || name == 'ffprobe.exe')) {
          _extractTo(f, p.join(args[1], name));
        }
      }
    } finally {
      input.closeSync();
    }
  }

  Future<void> _download(String url, String dest, String label) async {
    final tmp = '$dest.part';
    final client = http.Client();
    try {
      _setStatus('Завантаження $label…', 0);
      final res = await client.send(http.Request('GET', Uri.parse(url)));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode} при завантаженні $label');
      }
      final total = res.contentLength ?? 0;
      var got = 0;
      var shown = 0;
      final sink = File(tmp).openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        // Файл на 100 МБ — це тисячі шматків; оновлюємо екран лише раз на відсоток.
        if (total > 0 && got * 100 ~/ total != shown) {
          shown = got * 100 ~/ total;
          _setStatus('Завантаження $label…', got / total);
        }
      }
      await sink.close();
      await File(tmp).rename(dest);
    } finally {
      client.close();
      _setStatus(null, null);
      try {
        if (await File(tmp).exists()) await File(tmp).delete();
      } catch (_) {}
    }
  }

  void _setStatus(String? s, double? prog) {
    status = s;
    progress = prog;
    notifyListeners();
  }
}
