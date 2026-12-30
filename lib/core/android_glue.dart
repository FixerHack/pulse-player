import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../download/downloader.dart';
import '../import/importer.dart';
import '../services.dart';
import '../ui/nav.dart';
import 'platform.dart';

/// Android-специфіка: «Поділитися → Pulse», дозволи, імпорт музики з телефону.
class AndroidGlue {
  AndroidGlue._();

  static const _ch = MethodChannel('pulse/android');

  static Future<void> init() async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'shared') _openShared(call.arguments as String?);
    });
    try {
      _openShared(await _ch.invokeMethod<String>('takeSharedText'));
    } catch (e) {
      debugPrint('shared text failed: $e');
    }
    // Android 13+: без дозволу сповіщення з кнопками плеєра можуть не показуватися.
    if (await Permission.notification.isDenied) await Permission.notification.request();
    // yt-dlp і ffmpeg розпаковуються при першому запуску — робимо це заздалегідь у фоні.
    app.tools.ensureFfmpeg();
  }

  /// З YouTube/SoundCloud ділляться текстом на кшталт «Назва https://…» — беремо посилання.
  static void _openShared(String? text) {
    final url = Downloader.extractUrl(text);
    if (url == null) return;
    app.nav.pendingUrl = url;
    // Поділилися — значить, хочуть завантажити: не змушуємо тиснути ще одну кнопку.
    app.nav.pendingStart = true;
    app.nav.go(const DownloadsRoute());
  }

  /// Імпорт усієї музики, що вже є на телефоні. Повертає результат або null, якщо доступу немає.
  static Future<ImportResult?> importDeviceMusic() async {
    // Android 13+ — окремий дозвіл на аудіо, старші — доступ до сховища.
    final audio = await Permission.audio.request();
    final granted = audio.isGranted || (await Permission.storage.request()).isGranted;
    if (!granted) return null;
    final paths = await Tools.scanDeviceAudio();
    return app.importer.importPaths(paths);
  }
}
