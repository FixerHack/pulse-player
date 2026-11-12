import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/log.dart';
import '../core/paths.dart';
import '../core/platform.dart';
import 'exchange.dart';

/// Пристрій з Pulse, знайдений у локальній мережі.
class RemoteDevice {
  RemoteDevice({
    required this.name,
    required this.host,
    required this.port,
    required this.platform,
    this.tracks = 0,
  });
  final String name;
  final String host;
  final int port;
  final String platform;
  final int tracks;
}

/// Синхронізація бібліотек між пристроями в одній Wi-Fi мережі (без інтернету й хмари).
///
/// Один пристрій «приймає» (HTTP-сервер + відповідь на пошук по UDP), інший підключається
/// з 6-значним кодом. Обмін двосторонній: обидва в результаті мають об'єднану бібліотеку.
class SyncService extends ChangeNotifier {
  SyncService(this.ex);
  final LibraryExchange ex;

  static const discoveryPort = 45830;
  static const _ask = 'PULSE?';
  static const _android = MethodChannel('pulse/android');

  String get deviceName => isAndroid ? 'Телефон' : Platform.localHostname;
  String get platformName => isAndroid ? 'android' : Platform.operatingSystem;

  // ---------------- Сервер ----------------

  HttpServer? _http;
  RawDatagramSocket? _udp;
  String code = '';
  List<String> addresses = [];
  bool get serving => _http != null;
  int get port => _http?.port ?? 0;

  /// Що зараз відбувається (для обох ролей).
  String? status;
  double? progress;
  String? lastResult;
  bool busy = false;

  Future<void> startServer() async {
    if (_http != null) return;
    code = (100000 + Random.secure().nextInt(900000)).toString();
    _http = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _http!.listen(_handle, onError: (Object e) => debugPrint('sync http: $e'));
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort, reuseAddress: true);
      _udp!.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = _udp?.receive();
        if (d == null || utf8.decode(d.data, allowMalformed: true) != _ask) return;
        final reply =
            'PULSE!${jsonEncode({'name': deviceName, 'port': port, 'platform': platformName, 'tracks': ex.lib.songs.length})}';
        _udp?.send(utf8.encode(reply), d.address, d.port);
      });
    } catch (e) {
      // Порт пошуку зайнятий — підключитися все одно можна вручну за адресою.
      debugPrint('sync udp: $e');
    }
    if (isAndroid) await _android.invokeMethod('multicastLock', true).catchError((_) => null);
    await _lock(true);
    addresses = await _localAddresses();
    notifyListeners();
  }

  Future<void> stopServer() async {
    await _http?.close(force: true);
    _http = null;
    _udp?.close();
    _udp = null;
    if (isAndroid) await _android.invokeMethod('multicastLock', false).catchError((_) => null);
    await _lock(false);
    notifyListeners();
  }

  static Future<List<String>> _localAddresses() async {
    final out = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.address.startsWith('169.254')) out.add(a.address);
      }
    }
    return out;
  }

  Directory get _inbox => Directory(p.join(AppPaths.temp.path, 'sync_in'));

  static final _songName = RegExp(r'^[0-9a-f]{40}\.[a-z0-9]{1,5}$');
  static final _coverName = RegExp(r'^[\w.\-]{1,120}$');

  bool _authorized(HttpRequest r) {
    final got = r.headers.value('x-pulse-code') ?? '';
    // Порівняння без раннього виходу — щоб код не можна було підібрати за часом відповіді.
    if (got.length != code.length) return false;
    var diff = 0;
    for (var i = 0; i < got.length; i++) {
      diff |= got.codeUnitAt(i) ^ code.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> _handle(HttpRequest r) async {
    final res = r.response;
    try {
      final seg = r.uri.pathSegments;
      if (seg.length < 2 || seg[0] != 'pulse') return await _send(res, 404, {'error': 'not found'});
      if (seg[1] == 'info') {
        return await _send(res, 200, {
          'name': deviceName,
          'platform': platformName,
          'tracks': ex.lib.songs.length,
        });
      }
      if (!_authorized(r)) return await _send(res, 401, {'error': 'Неправильний код'});

      switch ((r.method, seg[1])) {
        case ('GET', 'manifest'):
          _setStatus('Підключився інший пристрій…', null);
          return await _send(res, 200, await ex.buildManifest(device: deviceName));
        case ('GET', 'song') when seg.length == 3 && _songName.hasMatch(seg[2]):
          return await _sendFile(r, AppPaths.song(seg[2]));
        case ('GET', 'cover') when seg.length == 3 && _coverName.hasMatch(seg[2]):
          return await _sendFile(r, AppPaths.cover(seg[2])!);
        case ('PUT', 'song') when seg.length == 3 && _songName.hasMatch(seg[2]):
          await _receive(r, p.join(_inbox.path, seg[2]));
          return await _send(res, 200, {'ok': true});
        case ('PUT', 'cover') when seg.length == 3 && _coverName.hasMatch(seg[2]):
          await _receive(r, p.join(_inbox.path, 'covers', seg[2]));
          return await _send(res, 200, {'ok': true});
        case ('POST', 'merge'):
          final body = await utf8.decoder.bind(r).join();
          final m = jsonDecode(body) as Map<String, dynamic>;
          busy = true;
          final stats = await ex.merge(
            m,
            _InboxSource(_inbox),
            progress: (s, d, t) => _setStatus('Синхронізація: $s', t == 0 ? null : d / t),
          );
          busy = false;
          lastResult = 'Синхронізовано з «${m['device'] ?? 'іншим пристроєм'}»: $stats';
          _setStatus(null, null);
          await _clearInbox();
          return await _send(res, 200, {'added': stats.added, 'updated': stats.updated});
      }
      return await _send(res, 404, {'error': 'not found'});
    } catch (e) {
      busy = false;
      _setStatus(null, null);
      debugPrint('sync request failed: $e');
      try {
        await _send(res, 500, {'error': '$e'});
      } catch (_) {}
    }
  }

  Future<void> _receive(HttpRequest r, String dest) async {
    await Directory(p.dirname(dest)).create(recursive: true);
    final tmp = '$dest.part';
    final sink = File(tmp).openWrite();
    await sink.addStream(r);
    await sink.close();
    await File(tmp).rename(dest);
  }

  Future<void> _clearInbox() async {
    try {
      if (await _inbox.exists()) await _inbox.delete(recursive: true);
    } catch (_) {}
  }

  static Future<void> _send(HttpResponse res, int status, Object body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  /// Віддає файл; підтримує «Range: bytes=N-», щоб клієнт міг докачати обірваний файл.
  static Future<void> _sendFile(HttpRequest r, String path) async {
    final res = r.response;
    final f = File(path);
    if (!await f.exists()) return _send(res, 404, {'error': 'no file'});
    final len = await f.length();
    final m = RegExp(r'^bytes=(\d+)-$').firstMatch(r.headers.value(HttpHeaders.rangeHeader) ?? '');
    final start = m == null ? 0 : int.parse(m.group(1)!);
    res.headers.contentType = ContentType.binary;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (start > 0 && start < len) {
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${len - 1}/$len');
    }
    res.headers.contentLength = len - (start < len ? start : 0);
    await res.addStream(f.openRead(start < len ? start : 0));
    await res.close();
  }

  // ---------------- Пошук пристроїв ----------------

  /// Розсилає запит у мережу й збирає відповіді протягом [wait].
  Future<List<RemoteDevice>> discover({Duration wait = const Duration(seconds: 2)}) async {
    if (isAndroid) await _android.invokeMethod('multicastLock', true).catchError((_) => null);
    final found = <String, RemoteDevice>{};
    final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    sock.broadcastEnabled = true;
    final own = await _localAddresses();
    sock.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = sock.receive();
      if (d == null) return;
      final text = utf8.decode(d.data, allowMalformed: true);
      if (!text.startsWith('PULSE!')) return;
      try {
        final j = jsonDecode(text.substring(6)) as Map<String, dynamic>;
        final host = d.address.address;
        if (own.contains(host) && serving) return; // це ми самі
        found['$host:${j['port']}'] = RemoteDevice(
          name: '${j['name']}',
          host: host,
          port: j['port'] as int,
          platform: '${j['platform']}',
          tracks: (j['tracks'] as int?) ?? 0,
        );
      } catch (_) {}
    });
    final msg = utf8.encode(_ask);
    final targets = {'255.255.255.255', for (final a in own) '${a.substring(0, a.lastIndexOf('.'))}.255'};
    for (var round = 0; round < 3; round++) {
      for (final t in targets) {
        try {
          sock.send(msg, InternetAddress(t), discoveryPort);
        } catch (_) {}
      }
      await Future<void>.delayed(wait ~/ 3);
    }
    sock.close();
    if (isAndroid && !serving) await _android.invokeMethod('multicastLock', false).catchError((_) => null);
    return found.values.toList();
  }

  /// Перевірка адреси, введеної вручну (наприклад, «192.168.0.12:51234»).
  Future<RemoteDevice?> probe(String host, int port) async {
    try {
      final j = await _getJson(host, port, 'info', '');
      return RemoteDevice(
        name: '${j['name']}',
        host: host,
        port: port,
        platform: '${j['platform']}',
        tracks: (j['tracks'] as int?) ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  // ---------------- Клієнт ----------------

  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 10);

  /// Скільки разів поспіль передача не вдалася навіть після повторів.
  /// Якщо багато — зв'язку немає, і далі кожен трек марно чекатиме тайм-аут.
  int _consecutiveFailures = 0;
  static const _maxConsecutiveFailures = 4;
  static const _retryDelays = [Duration(seconds: 1), Duration(seconds: 3), Duration(seconds: 6), Duration(seconds: 12)];

  /// Виконує мережеву операцію з повторами. Помилки мережі повторюються, решта — ні.
  Future<T> _withRetry<T>(String what, Future<T> Function() op) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final v = await op();
        _consecutiveFailures = 0;
        return v;
      } on SyncException {
        rethrow;
      } catch (e) {
        final network = e is SocketException || e is HttpException || e is TimeoutException;
        if (!network) rethrow;
        if (attempt >= _retryDelays.length) {
          AppLog.w('sync', '$what: не вдалося після ${attempt + 1} спроб: $e');
          if (++_consecutiveFailures >= _maxConsecutiveFailures) {
            throw const TransferAborted(
              'Зв\'язок з іншим пристроєм втрачено. Тримайте обидва пристрої увімкненими в одній Wi-Fi мережі '
              'й запустіть синхронізацію ще раз — уже отримані треки повторно не качатимуться.',
            );
          }
          rethrow;
        }
        AppLog.i('sync', '$what: спроба ${attempt + 1} не вдалася ($e), повтор…');
        await Future<void>.delayed(_retryDelays[attempt]);
      }
    }
  }

  Future<void> _lock(bool on) async {
    if (isAndroid) await _android.invokeMethod('syncLock', on).catchError((_) => null);
  }

  Uri _uri(String host, int port, String path) =>
      Uri(scheme: 'http', host: host, port: port, path: '/pulse/$path');

  Future<Map<String, dynamic>> _getJson(String host, int port, String path, String code) async {
    final req = await _client.getUrl(_uri(host, port, path));
    req.headers.set('x-pulse-code', code);
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    if (res.statusCode == 401) throw const SyncException('Неправильний код');
    if (res.statusCode != 200) throw SyncException('Помилка ${res.statusCode}');
    return jsonDecode(body) as Map<String, dynamic>;
  }

  /// Повна двостороння синхронізація з [d].
  Future<void> syncWith(RemoteDevice d, String code) async {
    if (busy) return;
    busy = true;
    lastResult = null;
    _consecutiveFailures = 0;
    await _lock(true);
    try {
      _setStatus('Підключення до «${d.name}»…', null);
      final remote = await _withRetry('manifest', () => _getJson(d.host, d.port, 'manifest', code));

      // 1) Забираємо собі все нове з того пристрою.
      final pulled = await ex.merge(
        remote,
        _HttpSource(this, d, code),
        progress: (s, done, total) =>
            _setStatus('Отримання: $s ($done/$total)', total == 0 ? null : done / total),
      );

      // 2) Відправляємо треки, яких там немає.
      final missing = await ex.missingIn(remote);
      for (var i = 0; i < missing.length; i++) {
        final s = missing[i];
        _setStatus('Відправка треків (${i + 1}/${missing.length})', (i + 1) / missing.length);
        await _put(d, code, 'song/${s.fileName}', AppPaths.song(s.fileName));
        final c = AppPaths.cover(s.coverFile);
        if (c != null && await File(c).exists()) await _put(d, code, 'cover/${s.coverFile}', c);
      }

      // 3) Просимо той пристрій злити нашу (вже об'єднану) бібліотеку в себе.
      _setStatus('Завершення на «${d.name}»…', null);
      final manifest = await ex.buildManifest(device: deviceName);
      final req = await _client.postUrl(_uri(d.host, d.port, 'merge'));
      req.headers
        ..set('x-pulse-code', code)
        ..contentType = ContentType.json;
      req.write(jsonEncode(manifest));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode != 200) throw SyncException('Інший пристрій не зміг зберегти зміни: $body');
      final pushed = jsonDecode(body) as Map<String, dynamic>;
      lastResult =
          'Готово! Отримано треків: ${pulled.added}, відправлено: ${pushed['added'] ?? missing.length}'
          '${pulled.playlistsAdded + pulled.playlistsUpdated > 0 ? ', плейлистів оновлено: ${pulled.playlistsAdded + pulled.playlistsUpdated}' : ''}';
    } on SyncException catch (e) {
      lastResult = e.message;
    } on TransferAborted catch (e) {
      lastResult = e.message;
    } on SocketException {
      lastResult = 'Немає зв\'язку з «${d.name}». Перевірте, що обидва пристрої в одній Wi-Fi мережі.';
    } catch (e) {
      lastResult = 'Помилка синхронізації: $e';
    } finally {
      busy = false;
      await _lock(serving); // сервер ще працює — блокування лишаємо
      _setStatus(null, null);
    }
  }

  /// Передача зависла, якщо стільки часу не прийшло жодного байта.
  static const _stall = Duration(seconds: 20);

  Future<void> _put(RemoteDevice d, String code, String path, String file) => _withRetry(path, () async {
    final req = await _client.putUrl(_uri(d.host, d.port, path));
    req.headers
      ..set('x-pulse-code', code)
      ..contentType = ContentType.binary
      ..contentLength = await File(file).length();
    await req.addStream(File(file).openRead());
    final res = await req.close().timeout(const Duration(seconds: 60));
    await res.drain<void>().timeout(_stall);
    if (res.statusCode != 200) throw SyncException('Не вдалося відправити файл (${res.statusCode})');
  });

  /// Завантажує файл у [dest]; після обриву докачує з місця зупинки (Range).
  Future<bool> _download(RemoteDevice d, String code, String path, String dest) => _withRetry(path, () async {
    final tmp = File('$dest.part');
    final have = await tmp.exists() ? await tmp.length() : 0;
    final req = await _client.getUrl(_uri(d.host, d.port, path));
    req.headers.set('x-pulse-code', code);
    if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200 && res.statusCode != HttpStatus.partialContent) {
      await res.drain<void>();
      if (res.statusCode == 404) return false;
      throw SyncException('Помилка ${res.statusCode} при отриманні файлу');
    }
    final append = res.statusCode == HttpStatus.partialContent;
    final sink = tmp.openWrite(mode: append ? FileMode.append : FileMode.write);
    try {
      await sink.addStream(res.timeout(_stall));
    } finally {
      await sink.close();
    }
    await tmp.rename(dest);
    return true;
  });

  void _setStatus(String? s, double? prog) {
    status = s;
    progress = prog;
    notifyListeners();
  }
}

class SyncException implements Exception {
  const SyncException(this.message);
  final String message;
}

class _HttpSource implements FileSource {
  _HttpSource(this.svc, this.d, this.code);
  final SyncService svc;
  final RemoteDevice d;
  final String code;

  @override
  Future<bool> fetchSong(String hash, String ext, String dest) =>
      svc._download(d, code, 'song/$hash.$ext', dest);

  @override
  Future<bool> fetchCover(String name, String dest) => svc._download(d, code, 'cover/$name', dest);
}

/// Файли, які інший пристрій уже завантажив сюди перед злиттям.
class _InboxSource implements FileSource {
  _InboxSource(this.dir);
  final Directory dir;

  Future<bool> _take(String from, String dest) async {
    final f = File(from);
    if (!await f.exists()) return false;
    try {
      await f.rename(dest);
    } on FileSystemException {
      await f.copy(dest);
      await f.delete();
    }
    return true;
  }

  @override
  Future<bool> fetchSong(String hash, String ext, String dest) => _take(p.join(dir.path, '$hash.$ext'), dest);

  @override
  Future<bool> fetchCover(String name, String dest) => _take(p.join(dir.path, 'covers', name), dest);
}
