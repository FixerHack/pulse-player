import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'paths.dart';

enum LogLevel { info, warn, error }

class LogEntry {
  LogEntry(this.time, this.level, this.tag, this.message);
  final DateTime time;
  final LogLevel level;
  final String tag;
  final String message;

  String get line {
    String two(int v) => v.toString().padLeft(2, '0');
    final t =
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.${time.millisecond.toString().padLeft(3, '0')}';
    final lv = switch (level) {
      LogLevel.info => 'I',
      LogLevel.warn => 'W',
      LogLevel.error => 'E',
    };
    return '$t $lv [$tag] $message';
  }
}

/// Журнал подій: останні записи в пам'яті (для сторінки «Журнал») і файл logs/pulse.log.
class AppLog extends ChangeNotifier {
  AppLog._();
  static final instance = AppLog._();

  static const _maxEntries = 3000;
  static const _maxFileBytes = 2 * 1024 * 1024;

  final List<LogEntry> entries = [];
  IOSink? _sink;
  int _written = 0;
  bool _notifyScheduled = false;

  String get filePath => p.join(AppPaths.root.path, 'logs', 'pulse.log');

  /// Викликається після AppPaths.init. Перехоплює debugPrint і неперехоплені помилки.
  Future<void> init() async {
    final f = File(filePath);
    await f.parent.create(recursive: true);
    // Простий «ротаційний» журнал: старий файл зберігаємо як pulse.old.log.
    if (await f.exists() && await f.length() > _maxFileBytes) {
      await f.rename(p.join(f.parent.path, 'pulse.old.log'));
    }
    // Розмір рахуємо ДО openWrite: файл створюється лише з першим записом,
    // а length() неіснуючого файлу кидає виняток (перший запуск зависав на заставці).
    final log = File(filePath);
    _written = await log.exists() ? await log.length() : 0;
    _sink = log.openWrite(mode: FileMode.append);

    final originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) i('app', message);
      originalPrint(message, wrapWidth: wrapWidth);
    };
    final originalOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      e('flutter', '${details.exceptionAsString()}\n${details.stack ?? ''}');
      originalOnError?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      e('uncaught', '$error\n$stack');
      return true;
    };
    i('app', '── Pulse запущено · ${Platform.operatingSystem} ${Platform.operatingSystemVersion} ──');
  }

  static void i(String tag, String m) => instance._add(LogLevel.info, tag, m);
  static void w(String tag, String m) => instance._add(LogLevel.warn, tag, m);
  static void e(String tag, String m) => instance._add(LogLevel.error, tag, m);

  void _add(LogLevel level, String tag, String message) {
    final entry = LogEntry(DateTime.now(), level, tag, message.trimRight());
    entries.add(entry);
    if (entries.length > _maxEntries) entries.removeRange(0, entries.length - _maxEntries);
    final line = '${entry.line}\n';
    if (_sink != null && _written < _maxFileBytes * 2) {
      _sink!.write(line);
      _written += line.length;
    }
    // Логів буває багато (прогрес завантажень) — оновлюємо екран не частіше ніж 4 рази на секунду.
    if (!_notifyScheduled) {
      _notifyScheduled = true;
      Timer(const Duration(milliseconds: 250), () {
        _notifyScheduled = false;
        notifyListeners();
      });
    }
  }

  String dump({bool errorsOnly = false}) =>
      entries.where((x) => !errorsOnly || x.level != LogLevel.info).map((x) => x.line).join('\n');

  Future<void> clear() async {
    entries.clear();
    await _sink?.flush();
    await _sink?.close();
    _sink = File(filePath).openWrite(mode: FileMode.write);
    _written = 0;
    notifyListeners();
  }
}
