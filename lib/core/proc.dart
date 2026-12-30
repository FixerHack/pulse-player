import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

/// Запуск зовнішніх програм поза UI-потоком.
///
/// `Process.start` на Windows синхронно викликає CreateProcess, і поки антивірус перевіряє
/// yt-dlp.exe, інтерфейс стоїть. Тому процес запускає окремий ізолят — і зі зниженим
/// пріоритетом, щоб завантаження й аналіз не відбирали процесор у звуку та анімацій.
class BgProcess {
  BgProcess._(this.pid, this.exitCode);
  final int pid;

  /// Завершується після того, як оброблено весь вивід програми.
  final Future<int> exitCode;

  /// [coalescePrefix]: рядки прогресу з цим префіксом надсилаються не частіше ніж раз на 200 мс.
  static Future<BgProcess> start(
    String exe,
    List<String> args, {
    Map<String, String>? environment,
    required void Function(String line) onStdout,
    required void Function(String line) onStderr,
    String? coalescePrefix,
  }) async {
    final port = ReceivePort();
    final started = Completer<int>();
    final exit = Completer<int>();
    port.listen((m) {
      final (kind, value) = m as (String, Object);
      switch (kind) {
        case 'o':
          onStdout(value as String);
        case 'e':
          onStderr(value as String);
        case 'pid':
          started.complete(value as int);
        case 'exit':
          port.close();
          exit.complete(value as int);
        case 'error':
          port.close();
          if (!started.isCompleted) {
            started.completeError(ProcessException(exe, args, '$value'));
          } else if (!exit.isCompleted) {
            exit.complete(-1);
          }
      }
    });
    await Isolate.spawn(_hostMain, (port.sendPort, exe, args, environment, coalescePrefix));
    return BgProcess._(await started.future, exit.future);
  }

  /// Завершує процес разом із дочірніми (yt-dlp.exe — лише розпакувальник, качає його «дитина»).
  Future<void> kill() async {
    final id = pid;
    if (Platform.isWindows) {
      await Isolate.run(() => Process.runSync('taskkill', ['/PID', '$id', '/T', '/F']));
    } else {
      // Разом із JavaScript-рушієм, який інакше ще довго вантажив би процесор.
      for (final p in await Isolate.run(() => _withChildren(id))) {
        Process.killPid(p, ProcessSignal.sigkill);
      }
    }
  }
}

/// [root] і всі його нащадки за даними /proc (Android, Linux).
List<int> _withChildren(int root) {
  final children = <int, List<int>>{};
  try {
    for (final d in Directory('/proc').listSync(followLinks: false)) {
      final id = int.tryParse(d.path.split('/').last);
      if (id == null) continue;
      try {
        // «pid (назва) стан ppid …» — у назві теж бувають дужки й пробіли.
        final stat = File('/proc/$id/stat').readAsStringSync();
        final parent = int.parse(stat.substring(stat.lastIndexOf(')') + 2).split(' ')[1]);
        (children[parent] ??= []).add(id);
      } catch (_) {}
    }
  } catch (_) {}
  final out = [root];
  for (var i = 0; i < out.length; i++) {
    out.addAll(children[out[i]] ?? const []);
  }
  return out;
}

Future<void> _hostMain((SendPort, String, List<String>, Map<String, String>?, String?) a) async {
  final (out, exe, args, env, prefix) = a;
  final Process proc;
  try {
    proc = await Process.start(exe, args, environment: env);
  } catch (e) {
    out.send(('error', '$e'));
    return;
  }
  lowerPriority(proc.pid);
  out.send(('pid', proc.pid));

  String? held;
  Timer? timer;
  void flush() {
    timer?.cancel();
    timer = null;
    final h = held;
    held = null;
    if (h != null) out.send(('o', h));
  }

  Future<void> lines(Stream<List<int>> s, void Function(String) f) => s
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach(f)
      .catchError((_) {});

  final outDone = lines(proc.stdout, (l) {
    if (prefix != null && l.startsWith(prefix)) {
      held = l;
      timer ??= Timer(const Duration(milliseconds: 200), flush);
    } else {
      flush();
      out.send(('o', l));
    }
  });
  final errDone = lines(proc.stderr, (l) => out.send(('e', l)));
  final code = await proc.exitCode;
  // Після примусового завершення канал може тримати відкритим хтось із нащадків — не чекаємо вічно.
  await Future.wait([outDone, errDone]).timeout(const Duration(seconds: 5), onTimeout: () => const []);
  flush();
  out.send(('exit', code));
}

/// Виконати програму до кінця поза UI-потоком. Після [timeout] процес завершується.
Future<ProcessResult> runBg(
  String exe,
  List<String> args, {
  Map<String, String>? environment,
  Duration? timeout,
}) => Isolate.run(() async {
  final proc = await Process.start(exe, args, environment: environment);
  lowerPriority(proc.pid);
  const dec = Utf8Decoder(allowMalformed: true);
  final out = proc.stdout.transform(dec).join();
  final err = proc.stderr.transform(dec).join();
  var timedOut = false;
  final timer = timeout == null
      ? null
      : Timer(timeout, () {
          timedOut = true;
          Platform.isWindows
              ? Process.runSync('taskkill', ['/PID', '${proc.pid}', '/T', '/F'])
              : proc.kill(ProcessSignal.sigkill);
        });
  final code = await proc.exitCode;
  timer?.cancel();
  if (timedOut) throw TimeoutException('Програма не відповіла вчасно', timeout);
  return ProcessResult(proc.pid, code, await out, await err);
});

/// JSON від yt-dlp буває на кілька мегабайтів — розбираємо в ізоляті.
Future<Object?> decodeJsonBg(String text) => Isolate.run(() => jsonDecode(text));

/// Нижчий пріоритет процесора для процесу (і всіх, кого він запустить).
void lowerPriority(int pid) {
  try {
    if (Platform.isWindows) {
      final k = DynamicLibrary.open('kernel32.dll');
      final open = k.lookupFunction<Pointer Function(Uint32, Int32, Uint32), Pointer Function(int, int, int)>(
        'OpenProcess',
      );
      final set = k.lookupFunction<Int32 Function(Pointer, Uint32), int Function(Pointer, int)>(
        'SetPriorityClass',
      );
      final close = k.lookupFunction<Int32 Function(Pointer), int Function(Pointer)>('CloseHandle');
      final h = open(0x0200, 0, pid); // PROCESS_SET_INFORMATION
      if (h == nullptr) return;
      set(h, 0x4000); // BELOW_NORMAL_PRIORITY_CLASS
      close(h);
    } else {
      final set = DynamicLibrary.process()
          .lookupFunction<Int32 Function(Int32, Uint32, Int32), int Function(int, int, int)>('setpriority');
      set(0, pid, 10); // PRIO_PROCESS, nice +10
    }
  } catch (_) {
    // Пріоритет — лише оптимізація.
  }
}
