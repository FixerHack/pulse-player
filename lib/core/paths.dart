import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Усі шляхи до даних застосунку.
///
/// `%APPDATA%\Pulse\`
///   songs\    — копії імпортованих треків (ім'я = хеш вмісту)
///   covers\   — обкладинки
///   bin\      — yt-dlp, ffmpeg
///   temp\     — тимчасові файли завантажень
class AppPaths {
  AppPaths._();

  static late Directory root;
  static late Directory songs;
  static late Directory covers;
  static late Directory bin;
  static late Directory temp;
  static late Directory analysis;

  /// [rootOverride] — для тестів: усі дані в заданій папці.
  static Future<void> init({Directory? rootOverride}) async {
    if (rootOverride != null) {
      root = rootOverride;
    } else if (Platform.isAndroid) {
      // Внутрішня папка застосунку: треки не видно іншим програмам і їх не зачепить очищення «Завантажень».
      root = await getApplicationSupportDirectory();
    } else {
      final base =
          Platform.environment['APPDATA'] ??
          p.join(Platform.environment['USERPROFILE'] ?? '.', 'AppData', 'Roaming');
      root = Directory(p.join(base, 'Pulse'));
    }
    covers = Directory(p.join(root.path, 'covers'));
    bin = Directory(p.join(root.path, 'bin'));
    temp = Directory(p.join(root.path, 'temp'));
    analysis = Directory(p.join(root.path, 'analysis'));
    songs = Directory(p.join(root.path, 'songs'));
    // Залишки перерваних завантажень з минулого запуску.
    try {
      if (await temp.exists()) await temp.delete(recursive: true);
    } catch (_) {}
    for (final d in [root, covers, bin, temp, songs, analysis]) {
      await d.create(recursive: true);
    }
    await _applyPendingRestore();
  }

  /// Дозволяє перенести папку songs в інше місце (з налаштувань).
  static Future<void> setSongsDir(String path) async {
    songs = Directory(path);
    await songs.create(recursive: true);
  }

  static String restoreDir() => p.join(root.path, 'restore');

  /// Якщо користувач відновив резервну копію — підміняємо дані до відкриття бази.
  static Future<void> _applyPendingRestore() async {
    final stage = Directory(restoreDir());
    final db = File(p.join(stage.path, 'library.sqlite'));
    if (!await db.exists()) return;
    try {
      for (final name in ['library.sqlite-wal', 'library.sqlite-shm']) {
        final f = File(p.join(root.path, name));
        if (await f.exists()) await f.delete();
      }
      await db.copy(dbFile());
      final settings = File(p.join(stage.path, 'settings.json'));
      if (await settings.exists()) await settings.copy(settingsFile());
      for (final (sub, target) in [('covers', covers), ('analysis', analysis), ('songs', songs)]) {
        final src = Directory(p.join(stage.path, sub));
        if (!await src.exists()) continue;
        await for (final e in src.list()) {
          if (e is File) await e.copy(p.join(target.path, p.basename(e.path)));
        }
      }
    } finally {
      await stage.delete(recursive: true);
    }
  }

  static String settingsFile() => p.join(root.path, 'settings.json');
  static String stateFile() => p.join(root.path, 'state.json');
  static String dbFile() => p.join(root.path, 'library.sqlite');

  static String song(String fileName) => p.join(songs.path, fileName);
  static String? cover(String? fileName) => fileName == null ? null : p.join(covers.path, fileName);

  static String ytDlp() => p.join(bin.path, 'yt-dlp.exe');
  static String ffmpeg() => p.join(bin.path, 'ffmpeg.exe');
  static String deno() => p.join(bin.path, 'deno.exe');

  /// Хвильова форма та спектр для візуалізатора (результат аналізу).
  static String waveFile(String hash) => p.join(analysis.path, '$hash.wave');
  static String specFile(String hash) => p.join(analysis.path, '$hash.spec');
}
