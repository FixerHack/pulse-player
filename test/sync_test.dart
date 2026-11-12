import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/core/paths.dart';
import 'package:pulse/core/settings.dart';
import 'package:pulse/data/db.dart';
import 'package:pulse/data/library.dart';
import 'package:pulse/sync/exchange.dart';
import 'package:pulse/sync/pulse_archive.dart';
import 'package:pulse/sync/sync_service.dart';

/// Окрема «бібліотека» у власній папці (як інший пристрій).
class Dev {
  Dev(this.db, this.lib, this.ex);
  final AppDatabase db;
  final Library lib;
  final LibraryExchange ex;

  static Future<Dev> open(Directory root) async {
    await AppPaths.init(rootOverride: root);
    final settings = Settings();
    await settings.load();
    final db = AppDatabase();
    final lib = Library(db);
    await lib.init();
    return Dev(db, lib, LibraryExchange(lib, settings));
  }

  Future<void> close() async {
    lib.dispose();
    await db.close();
  }

  Future<int> addTrack(String hash, String title, {int plays = 0, bool liked = false, DateTime? modified}) async {
    await File(AppPaths.song('$hash.mp3')).writeAsBytes(List.filled(2048, hash.codeUnitAt(0)));
    await File(AppPaths.cover('$hash.jpg')!).writeAsBytes(List.filled(512, 7));
    return db
        .into(db.tracks)
        .insert(
          TracksCompanion.insert(
            title: title,
            artist: const Value('Тест'),
            fileName: '$hash.mp3',
            fileHash: hash,
            fileSize: 2048,
            format: 'mp3',
            coverFile: Value('$hash.jpg'),
            addedAt: DateTime(2026, 1, 1),
            playCount: Value(plays),
            liked: Value(liked),
            modifiedAt: Value(modified ?? DateTime(2026, 1, 1)),
          ),
        );
  }

  Future<Map<String, Song>> songs() async => {for (final s in await db.select(db.tracks).get()) s.fileHash: s};
}

String h(String c) => c * 40;

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('pulse_sync_'));
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test('архів: перенесення бібліотеки й злиття змін в обидва боки', () async {
    final rootA = Directory('${tmp.path}/A')..createSync();
    final rootB = Directory('${tmp.path}/B')..createSync();

    // Пристрій A: два треки, плейлист, історія.
    var a = await Dev.open(rootA);
    final a1 = await a.addTrack(h('a'), 'Перший', plays: 5, liked: true);
    final a2 = await a.addTrack(h('b'), 'Спільний (стара назва)', plays: 1);
    await a.lib.createPlaylist('Дорога', [a1, a2]);
    await a.lib.saveHistory(null, a1, DateTime(2026, 3, 1), 60000);
    final archiveA = '${tmp.path}/a.pulse';
    await PulseArchive.export(a.ex, archiveA);
    await a.close();

    // Пристрій B: той самий спільний трек, але перейменований пізніше і слуханий більше.
    var b = await Dev.open(rootB);
    await b.addTrack(h('b'), 'Спільний (нова назва)', plays: 9, modified: DateTime(2026, 6, 1));
    final stats = await PulseArchive.import(b.ex, archiveA, applySettings: false);
    expect(stats.added, 1);
    final sb = await b.songs();
    expect(sb.length, 2);
    expect(sb[h('a')]!.liked, isTrue);
    expect(sb[h('a')]!.playCount, 5);
    expect(File(AppPaths.song('${h('a')}.mp3')).existsSync(), isTrue);
    expect(File(AppPaths.cover('${h('a')}.jpg')!).existsSync(), isTrue);
    // Новіша зміна на B перемагає, лічильник — максимальний.
    expect(sb[h('b')]!.title, 'Спільний (нова назва)');
    expect(sb[h('b')]!.playCount, 9);
    final pls = await b.db.select(b.db.playlists).get();
    expect(pls.single.name, 'Дорога');
    expect((await b.db.select(b.db.playlistEntries).get()).length, 2);
    expect((await b.db.select(b.db.playHistory).get()).length, 1);
    // Повторний імпорт нічого не дублює.
    final again = await PulseArchive.import(b.ex, archiveA, applySettings: false);
    expect(again.added, 0);
    expect((await b.db.select(b.db.playHistory).get()).length, 1);
    final archiveB = '${tmp.path}/b.pulse';
    await PulseArchive.export(b.ex, archiveB);
    await b.close();

    // Назад на A: тепер і там нова назва й 9 прослуховувань.
    a = await Dev.open(rootA);
    await PulseArchive.import(a.ex, archiveB, applySettings: false);
    final sa = await a.songs();
    expect(sa[h('b')]!.title, 'Спільний (нова назва)');
    expect(sa[h('b')]!.playCount, 9);
    await a.close();
  });

  test('синхронізація по мережі (localhost): двосторонній обмін', () async {
    final rootA = Directory('${tmp.path}/A')..createSync();
    final rootB = Directory('${tmp.path}/B')..createSync();

    // «Інший пристрій» — окремий ізолят зі своєю папкою даних і своїм сервером.
    final fromServer = ReceivePort();
    final events = StreamIterator(fromServer);
    await Isolate.spawn(_serverMain, [fromServer.sendPort, rootB.path]);
    expect(await events.moveNext(), isTrue);
    final info = events.current as List; // [port, code, SendPort]
    final port = info[0] as int, code = info[1] as String, toServer = info[2] as SendPort;

    final a = await Dev.open(rootA);
    await a.addTrack(h('c'), 'З телефону');
    final sync = SyncService(a.ex);

    // Неправильний код відхиляється.
    final device = RemoteDevice(name: 'B', host: '127.0.0.1', port: port, platform: 'test');
    await sync.syncWith(device, '000000');
    expect(sync.lastResult, contains('Неправильний код'));

    await sync.syncWith(device, code);
    expect(sync.lastResult, startsWith('Готово'));
    final sa = await a.songs();
    expect(sa.keys, containsAll([h('c'), h('d')]), reason: 'A отримав трек з B');
    expect(File(AppPaths.song('${h('d')}.mp3')).lengthSync(), 2048);

    toServer.send('list');
    expect(await events.moveNext(), isTrue);
    expect(events.current as List, containsAll([h('c'), h('d')]), reason: 'B отримав трек з A');
    toServer.send('stop');
    await a.close();
    fromServer.close();
  });
}

Future<void> _serverMain(List<Object> args) async {
  final out = args[0] as SendPort;
  final b = await Dev.open(Directory(args[1] as String));
  await b.addTrack(h('d'), 'З комп\'ютера');
  final sync = SyncService(b.ex);
  await sync.startServer();
  final inbox = ReceivePort();
  out.send([sync.port, sync.code, inbox.sendPort]);
  await for (final msg in inbox) {
    if (msg == 'list') out.send((await b.songs()).keys.toList());
    if (msg == 'stop') {
      await sync.stopServer();
      await b.close();
      inbox.close();
    }
  }
}
