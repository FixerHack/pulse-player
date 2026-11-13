import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../audio/player_engine.dart';
import '../core/log.dart';
import '../core/paths.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/library.dart';
import 'guest_page.dart';

enum RequestStatus { pending, queued, played, rejected }

class GuestRequest {
  GuestRequest({required this.id, required this.guestId, required this.guestName, required this.songId});
  final int id;
  final String guestId;
  final String guestName;
  final int songId;
  final DateTime at = DateTime.now();
  RequestStatus status = RequestStatus.pending;
  String? note;
}

/// Вечірка з гостями: спільна черга через браузер, обмеження й режим ведучого.
///
/// Гості в тій самій Wi-Fi відкривають сторінку за QR-кодом (нічого не встановлюють),
/// шукають треки у вашій бібліотеці й замовляють їх. Замовлення потрапляють у звичайну
/// чергу Pulse — одразу або після схвалення ведучого.
class GuestParty extends ChangeNotifier {
  GuestParty(this.library, this.player, this.settings);
  final Library library;
  final PlayerEngine player;
  final Settings settings;

  HttpServer? _http;
  bool get active => _http != null;
  int get port => _http?.port ?? 0;
  List<String> addresses = [];
  String? get url => addresses.isEmpty || !active ? null : 'http://${addresses.first}:$port/';

  final List<GuestRequest> requests = [];
  int _nextId = 1;

  /// Гості, яких бачили (id → ім'я).
  final Map<String, String> guests = {};

  // ---- Налаштування вечірки (зберігаються в Settings) ----
  String get partyName => settings.partyName;
  bool get hostApproval => settings.partyHostApproval;
  int get maxPerGuest => settings.partyMaxPerGuest;
  bool get noRepeats => settings.partyNoRepeats;
  Set<String> get blocked => settings.partyBlocked.toSet();

  List<GuestRequest> get pending => requests.where((r) => r.status == RequestStatus.pending).toList();

  Future<void> start() async {
    if (_http != null) return;
    // Намагаємось узяти «гарний» порт, щоб адреса не змінювалась між вечірками.
    for (final p in [8642, 8643, 8644, 0]) {
      try {
        _http = await HttpServer.bind(InternetAddress.anyIPv4, p);
        break;
      } catch (_) {}
    }
    _http!.listen(_handle, onError: (Object e) => debugPrint('party http: $e'));
    addresses = await _localAddresses();
    player.addListener(_onPlayer);
    AppLog.i('party', 'Вечірка відкрита: $url');
    notifyListeners();
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
    player.removeListener(_onPlayer);
    notifyListeners();
  }

  void clearHistory() {
    requests.removeWhere((r) => r.status != RequestStatus.pending && r.status != RequestStatus.queued);
    notifyListeners();
  }

  // ---------------- Ведучий ----------------

  Future<void> approve(GuestRequest r) async {
    if (r.status != RequestStatus.pending) return;
    r.status = RequestStatus.queued;
    await _enqueue(r.songId);
    notifyListeners();
  }

  void reject(GuestRequest r, {String? note}) {
    if (r.status != RequestStatus.pending) return;
    r.status = RequestStatus.rejected;
    r.note = note;
    notifyListeners();
  }

  Future<void> approveAll() async {
    for (final r in pending) {
      await approve(r);
    }
  }

  void toggleBlocked(Song s) {
    final b = settings.partyBlocked.toList();
    b.contains(s.fileHash) ? b.remove(s.fileHash) : b.add(s.fileHash);
    settings.update((x) => x.partyBlocked = b);
    notifyListeners();
  }

  Future<void> _enqueue(int songId) async {
    if (player.current == null || (!player.playing && player.upNext.isEmpty)) {
      await player.playSongs([songId]);
    } else {
      await player.addToQueue([songId]);
    }
  }

  /// Позначаємо замовлення зіграними — вони більше не займають ліміт гостя.
  int? _lastCurrent;
  void _onPlayer() {
    final cur = player.current?.id;
    if (cur == _lastCurrent) return;
    _lastCurrent = cur;
    var changed = false;
    for (final r in requests) {
      if (r.status == RequestStatus.queued && r.songId == cur) {
        r.status = RequestStatus.played;
        changed = true;
      }
    }
    // Замовлення, яких уже немає в черзі (ведучий прибрав), теж звільняють ліміт.
    final upcoming = {player.current?.id, ...player.upNext.map((s) => s.id)};
    for (final r in requests) {
      if (r.status == RequestStatus.queued && !upcoming.contains(r.songId)) {
        r.status = RequestStatus.played;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  // ---------------- Правила ----------------

  /// null — можна замовити; інакше пояснення для гостя.
  String? _check(String guestId, Song s) {
    if (blocked.contains(s.fileHash)) return 'Ведучий вимкнув цей трек для замовлень';
    final upcoming = player.upNext.map((x) => x.id).toSet();
    if (player.current?.id == s.id) return 'Цей трек зараз грає';
    if (upcoming.contains(s.id) ||
        requests.any((r) => r.songId == s.id && r.status == RequestStatus.pending)) {
      return 'Цей трек уже в черзі';
    }
    if (noRepeats &&
        requests.any(
          (r) => r.songId == s.id && r.status == RequestStatus.played && DateTime.now().difference(r.at).inHours < 3,
        )) {
      return 'Цей трек уже грав на цій вечірці';
    }
    final mine = requests
        .where((r) => r.guestId == guestId && (r.status == RequestStatus.pending || r.status == RequestStatus.queued))
        .length;
    if (maxPerGuest > 0 && mine >= maxPerGuest) {
      return 'Ліміт: не більше $maxPerGuest замовлень у черзі одночасно. Зачекайте, поки зіграють ваші треки';
    }
    return null;
  }

  // ---------------- HTTP ----------------

  static final _guestRe = RegExp(r'^[A-Za-z0-9]{8,40}$');

  Future<void> _handle(HttpRequest r) async {
    final res = r.response;
    res.headers.set('cache-control', 'no-store');
    try {
      final seg = r.uri.pathSegments;
      if (seg.isEmpty || seg.first == 'index.html') {
        res.headers.contentType = ContentType.html;
        res.write(guestPageHtml);
        return await res.close();
      }
      if (seg.first == 'cover' && seg.length == 2) return await _cover(res, seg[1]);
      if (seg.first != 'api' || seg.length < 2) return await _json(res, 404, {'error': 'not found'});

      final guestId = r.headers.value('x-guest') ?? '';
      if (!_guestRe.hasMatch(guestId)) return await _json(res, 400, {'error': 'no guest id'});
      final name = _clean(Uri.decodeComponent(r.headers.value('x-guest-name') ?? ''));
      if (name.isNotEmpty && guests[guestId] != name) {
        guests[guestId] = name;
        notifyListeners();
      }

      switch ((r.method, seg[1])) {
        case ('GET', 'state'):
          return await _json(res, 200, _state(guestId));
        case ('GET', 'search'):
          return await _json(res, 200, _search(guestId, r.uri.queryParameters['q'] ?? ''));
        case ('POST', 'request'):
          final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map<String, dynamic>;
          return await _json(res, 200, await _request(guestId, '${body['song']}'));
      }
      return await _json(res, 404, {'error': 'not found'});
    } catch (e) {
      debugPrint('party request failed: $e');
      try {
        await _json(res, 500, {'error': 'Помилка сервера'});
      } catch (_) {}
    }
  }

  static String _clean(String s) {
    final t = s.replaceAll(RegExp(r'[\x00-\x1f<>]'), '').trim();
    return t.length > 24 ? t.substring(0, 24) : t;
  }

  Map<String, dynamic> _songJson(Song s, String guestId) => {
    'id': s.fileHash,
    'title': s.title,
    'artist': s.artist,
    'ms': s.durationMs,
    'cover': s.coverFile != null,
    if (blocked.contains(s.fileHash)) 'blocked': true,
  };

  Map<String, dynamic> _state(String guestId) {
    final cur = player.current;
    final byGuest = <int, String>{
      for (final r in requests)
        if (r.status == RequestStatus.queued || r.status == RequestStatus.pending) r.songId: r.guestName,
    };
    final mine = requests.where((r) => r.guestId == guestId).toList().reversed.take(15);
    return {
      'party': partyName,
      'approval': hostApproval,
      'limit': maxPerGuest,
      if (cur != null) 'now': {..._songJson(cur, guestId), 'playing': player.playing},
      'queue': [
        for (final s in player.upNext.take(25)) {..._songJson(s, guestId), 'by': ?byGuest[s.id]},
      ],
      'pending': pending.length,
      'mine': [
        for (final r in mine)
          if (library.byId[r.songId] != null)
            {..._songJson(library.byId[r.songId]!, guestId), 'status': r.status.name, 'note': ?r.note},
      ],
    };
  }

  Map<String, dynamic> _search(String guestId, String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    Iterable<Song> list = library.songs;
    if (words.isNotEmpty) {
      list = list.where((s) {
        final hay = '${s.title} ${s.artist} ${s.album}'.toLowerCase();
        return words.every(hay.contains);
      });
    } else {
      // Без запиту — найпопулярніше.
      list = [...library.songs]..sort((a, b) => b.playCount.compareTo(a.playCount));
    }
    return {
      'results': [for (final s in list.take(40)) _songJson(s, guestId)],
    };
  }

  Future<Map<String, dynamic>> _request(String guestId, String hash) async {
    final s = library.songs.where((x) => x.fileHash == hash).firstOrNull;
    if (s == null) return {'ok': false, 'message': 'Трек не знайдено'};
    final why = _check(guestId, s);
    if (why != null) return {'ok': false, 'message': why};
    final req = GuestRequest(
      id: _nextId++,
      guestId: guestId,
      guestName: guests[guestId]?.isNotEmpty == true ? guests[guestId]! : 'Гість',
      songId: s.id,
    );
    requests.add(req);
    if (requests.length > 500) requests.removeAt(0);
    AppLog.i('party', '${req.guestName} замовив «${s.title}»');
    if (hostApproval) {
      notifyListeners();
      return {'ok': true, 'message': 'Надіслано ведучому — трек з\'явиться в черзі після схвалення'};
    }
    req.status = RequestStatus.queued;
    await _enqueue(s.id);
    notifyListeners();
    return {'ok': true, 'message': 'Додано в чергу!'};
  }

  Future<void> _cover(HttpResponse res, String hash) async {
    final s = library.songs.where((x) => x.fileHash == hash).firstOrNull;
    final path = AppPaths.cover(s?.coverFile);
    if (path == null || !await File(path).exists()) return _json(res, 404, {'error': 'no cover'});
    res.headers.contentType = path.endsWith('.png') ? ContentType('image', 'png') : ContentType('image', 'jpeg');
    res.headers.set('cache-control', 'max-age=3600');
    await res.addStream(File(path).openRead());
    await res.close();
  }

  static Future<void> _json(HttpResponse res, int status, Object body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  static Future<List<String>> _localAddresses() async {
    final out = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.address.startsWith('169.254')) out.add(a.address);
      }
    }
    // Домашні мережі (192.168.x / 10.x) — першими, віртуальні адаптери — в кінець.
    out.sort((a, b) => _rank(a).compareTo(_rank(b)));
    return out;
  }

  static int _rank(String a) => a.startsWith('192.168.') ? 0 : (a.startsWith('10.') ? 1 : 2);

  /// Випадковий id гостя (на випадок тестів).
  static String newGuestId() => List.generate(16, (_) => Random.secure().nextInt(36).toRadixString(36)).join();
}
