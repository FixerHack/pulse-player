import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:path/path.dart' as p;

import 'log.dart';
import 'proc.dart';
import 'paths.dart';

/// Версія застосунку (та сама, що в pubspec.yaml — перевіряє тест).
const appVersion = '0.6.4';

bool get isDesktop => Platform.isWindows || Platform.isMacOS || Platform.isLinux;
bool get isAndroid => Platform.isAndroid;

/// Телефонна розкладка: Android або дуже вузьке вікно.
bool isCompact(BuildContext context) => isAndroid || MediaQuery.sizeOf(context).width < 640;

/// Горизонтальний відступ сторінок: на телефоні менший.
double hpad(BuildContext context) => MediaQuery.sizeOf(context).width < 640 ? 16 : 32;

/// Стан вбудованих інструментів на Android (для налаштувань і сторінки завантажень).
enum AndroidToolsState { idle, preparing, ready, failed }

class ToolsException implements Exception {
  const ToolsException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Запуск yt-dlp і ffmpeg.
///
/// Windows: yt-dlp.exe / ffmpeg.exe / deno.exe у папці bin.
/// Android: Python + yt-dlp + ffmpeg + QuickJS з бібліотеки youtubedl-android (нативна частина в MainActivity.kt).
class Tools {
  Tools._();

  static const _ch = MethodChannel('pulse/android');

  static String? _python, _ytdlp, _ffmpeg, _qjs;
  static Map<String, String> _env = {};
  static Future<bool>? _androidInit;

  static final androidState = ValueNotifier<AndroidToolsState>(AndroidToolsState.idle);
  static String? androidError;

  static const _utf8Env = {'PYTHONIOENCODING': 'utf-8', 'PYTHONUTF8': '1'};

  /// На Android інструменти вбудовані — їх треба лише розпакувати при першому запуску (10–60 с).
  /// Якщо попередня спроба впала — наступний виклик пробує знову.
  static Future<bool> ensureAndroid() => _androidInit ??= () async {
    androidError = null;
    androidState.value = AndroidToolsState.preparing;
    final sw = Stopwatch()..start();
    AppLog.i('tools', 'Підготовка yt-dlp і ffmpeg (youtubedl-android)…');
    try {
      final m = await _ch
          .invokeMapMethod<String, Object?>('initTools')
          .timeout(
            const Duration(minutes: 3),
            onTimeout: () => throw const ToolsException('Підготовка триває надто довго (3 хв)'),
          );
      _python = m?['python'] as String?;
      _ytdlp = m?['ytdlp'] as String?;
      _ffmpeg = m?['ffmpeg'] as String?;
      _qjs = m?['qjs'] as String?;
      _env = ((m?['env'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
      final missing = [
        if (_python == null || !File(_python!).existsSync()) 'python ($_python)',
        if (_ytdlp == null || !File(_ytdlp!).existsSync()) 'yt-dlp ($_ytdlp)',
      ];
      if (missing.isNotEmpty) throw ToolsException('Не знайдено: ${missing.join(', ')}');
      AppLog.i(
        'tools',
        'Готово за ${sw.elapsed.inSeconds} с · ffmpeg: ${hasFfmpeg ? 'є' : 'немає'} · QuickJS: ${_qjsOk ? 'є' : 'немає'}',
      );
      androidState.value = AndroidToolsState.ready;
      return true;
    } catch (e) {
      androidError = e is PlatformException ? (e.message ?? e.code) : '$e';
      AppLog.e('tools', 'Не вдалося підготувати yt-dlp/ffmpeg: $androidError');
      androidState.value = AndroidToolsState.failed;
      _python = null;
      _androidInit = null;
      return false;
    }
  }();

  static bool get androidReady => androidState.value == AndroidToolsState.ready;
  static bool get _qjsOk => _qjs != null && File(_qjs!).existsSync();

  static bool get hasYtDlp => isAndroid ? androidReady : File(AppPaths.ytDlp()).existsSync();
  static bool get hasFfmpeg =>
      isAndroid ? (_ffmpeg != null && File(_ffmpeg!).existsSync()) : File(AppPaths.ffmpeg()).existsSync();
  static bool get hasJsRuntime => isAndroid ? _qjsOk : File(AppPaths.deno()).existsSync();

  /// Значення для --ffmpeg-location.
  static String get ffmpegLocation => isAndroid ? (_ffmpeg ?? '') : AppPaths.bin.path;

  /// YouTube тепер вимагає JavaScript-рушій, щоб розшифровувати посилання на звук.
  static List<String> get _jsArgs {
    if (isAndroid) return _qjsOk ? ['--js-runtimes', 'quickjs:$_qjs'] : const [];
    final deno = AppPaths.deno();
    return File(deno).existsSync() ? ['--js-runtimes', 'deno:$deno'] : const [];
  }

  static Future<(String, List<String>, Map<String, String>)> _cmd(List<String> args) async {
    if (isAndroid) {
      if (!await ensureAndroid()) {
        throw ToolsException('Завантажувач не готовий: ${androidError ?? 'невідома помилка'}');
      }
      // Кеш обов'язковий: розбір скрипта програвача YouTube у QuickJS на телефоні триває
      // десятки секунд, а з кешем робиться раз на кожну версію програвача.
      final cache = p.join(AppPaths.root.path, 'yt-dlp-cache');
      return (_python!, [_ytdlp!, '--cache-dir', cache, ..._jsArgs, ...args], {..._env, ..._utf8Env});
    }
    return (AppPaths.ytDlp(), [..._jsArgs, ...args], _utf8Env);
  }

  /// Скільки yt-dlp зараз працює і чи триває оновлення (Android).
  static int _ytDlpUsers = 0;
  static Completer<void>? _ytDlpIdle;
  static Future<void>? _ytDlpUpdate;

  /// На Android yt-dlp — один zip-файл, з якого Python довантажує модулі на ходу. Якщо підмінити
  /// його під час роботи, запущений yt-dlp падає, тож оновлення й робота чекають одне на одного.
  static Future<void> _enter() async {
    if (_ytDlpUpdate case final u?) {
      await u.timeout(const Duration(seconds: 90), onTimeout: () {}).catchError((_) {});
    }
    _ytDlpUsers++;
  }

  static void _leave() {
    if (--_ytDlpUsers > 0) return;
    _ytDlpIdle?.complete();
    _ytDlpIdle = null;
  }

  static String _short(List<String> args) => args.map((a) => a.contains(' ') ? '"$a"' : a).join(' ');

  /// Запуск із построковим виводом. Рядки прогресу ([P]…) приходять не частіше 5 разів на секунду.
  static Future<BgProcess> startYtDlp(
    List<String> args, {
    required void Function(String) onStdout,
    required void Function(String) onStderr,
  }) async {
    final (exe, a, env) = await _cmd(args);
    await _enter();
    AppLog.i('yt-dlp', '> yt-dlp ${_short(args)}');
    try {
      final proc = await BgProcess.start(
        exe,
        a,
        environment: env,
        onStdout: onStdout,
        onStderr: onStderr,
        coalescePrefix: '[P]',
      );
      unawaited(proc.exitCode.whenComplete(_leave));
      return proc;
    } catch (_) {
      _leave();
      rethrow;
    }
  }

  static Future<ProcessResult> runYtDlp(List<String> args, {Duration? timeout}) async {
    final (exe, a, env) = await _cmd(args);
    await _enter();
    AppLog.i('yt-dlp', '> yt-dlp ${_short(args)}');
    final ProcessResult r;
    try {
      r = await runBg(exe, a, environment: env, timeout: timeout);
    } finally {
      _leave();
    }
    final err = '${r.stderr}'.trim();
    if (r.exitCode != 0) {
      AppLog.e('yt-dlp', 'Код ${r.exitCode}: $err');
    } else if (err.isNotEmpty) {
      AppLog.w('yt-dlp', err);
    }
    return r;
  }

  /// Програма й змінні середовища ffmpeg (запускає його ізолят аналізатора).
  static Future<(String, Map<String, String>?)> ffmpegCommand() async {
    if (isAndroid) {
      if (!await ensureAndroid() || !hasFfmpeg) throw const ToolsException('ffmpeg недоступний');
      return (_ffmpeg!, _env);
    }
    return (AppPaths.ffmpeg(), null);
  }

  /// Оновлення yt-dlp (на Android — через youtubedl-android).
  static Future<void> updateYtDlp() async {
    if (isAndroid) {
      if (!await ensureAndroid()) return;
      while (_ytDlpUsers > 0) {
        await (_ytDlpIdle ??= Completer<void>()).future;
      }
      return _ytDlpUpdate ??= () async {
        final r = await _ch.invokeMethod<String>('updateYtDlp');
        AppLog.i('tools', 'Оновлення yt-dlp: $r');
      }().whenComplete(() => _ytDlpUpdate = null);
    }
    final r = await runBg(AppPaths.ytDlp(), ['-U']);
    AppLog.i('tools', 'yt-dlp -U: ${'${r.stdout}'.trim()} ${'${r.stderr}'.trim()}');
  }

  /// Шляхи до всіх аудіофайлів на телефоні (MediaStore). Потрібен дозвіл на читання музики.
  static Future<List<String>> scanDeviceAudio() async {
    final list = await _ch.invokeListMethod<String>('scanAudio');
    return list ?? const [];
  }
}
