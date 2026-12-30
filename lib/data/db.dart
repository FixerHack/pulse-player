import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../core/paths.dart';

part 'db.g.dart';

@DataClassName('Song')
class Tracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text()();
  TextColumn get artist => text().withDefault(const Constant(''))();
  TextColumn get album => text().withDefault(const Constant(''))();
  TextColumn get albumArtist => text().withDefault(const Constant(''))();
  TextColumn get genre => text().withDefault(const Constant(''))();
  IntColumn get year => integer().nullable()();
  IntColumn get trackNo => integer().nullable()();
  IntColumn get discNo => integer().nullable()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();

  /// Ім'я файлу в папці songs.
  TextColumn get fileName => text()();
  TextColumn get fileHash => text().unique()();
  IntColumn get fileSize => integer()();
  TextColumn get format => text()();
  IntColumn get bitrate => integer().nullable()();
  IntColumn get sampleRate => integer().nullable()();

  /// Ім'я файлу в папці covers.
  TextColumn get coverFile => text().nullable()();

  /// Звідки трек: шлях до оригінального файлу або URL.
  TextColumn get source => text().nullable()();
  DateTimeColumn get addedAt => dateTime()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
  BoolColumn get liked => boolean().withDefault(const Constant(false))();

  // ---- v2: аналіз і тексти ----
  RealColumn get bpm => real().nullable()();

  /// Тональність у нотації Camelot (наприклад, "8A") — зручно для зведення.
  TextColumn get musicalKey => text().nullable()();

  /// Середня гучність треку в dB (для вирівнювання гучності).
  RealColumn get loudness => real().nullable()();
  DateTimeColumn get analyzedAt => dateTime().nullable()();

  /// Текст пісні: LRC (синхронізований) або звичайний. Порожній рядок = шукали, не знайшли.
  TextColumn get lyrics => text().nullable()();

  // ---- v3: синхронізація ----
  /// Коли користувач востаннє змінював трек (теги, «улюблене», обкладинку).
  /// При синхронізації між пристроями перемагає новіша зміна.
  DateTimeColumn get modifiedAt => dateTime().nullable()();
}

@DataClassName('PlaylistRow')
class Playlists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
}

@DataClassName('PlaylistEntry')
class PlaylistEntries extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get playlistId => integer().references(Playlists, #id, onDelete: KeyAction.cascade)();
  IntColumn get trackId => integer().references(Tracks, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
}

@DataClassName('SmartPlaylistRow')
class SmartPlaylists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Правила у JSON (див. data/smart.dart).
  TextColumn get rules => text()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Історія прослуховувань для статистики.
@DataClassName('PlayRecord')
class PlayHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get trackId => integer().references(Tracks, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get playedAt => dateTime()();
  IntColumn get listenedMs => integer()();
}

@DriftDatabase(tables: [Tracks, Playlists, PlaylistEntries, SmartPlaylists, PlayHistory])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(NativeDatabase.createInBackground(File(AppPaths.dbFile())));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(tracks, tracks.bpm);
        await m.addColumn(tracks, tracks.musicalKey);
        await m.addColumn(tracks, tracks.loudness);
        await m.addColumn(tracks, tracks.analyzedAt);
        await m.addColumn(tracks, tracks.lyrics);
        await m.createTable(smartPlaylists);
        await m.createTable(playHistory);
      }
      if (from < 3) await m.addColumn(tracks, tracks.modifiedAt);
    },
    beforeOpen: (details) async {
      // Версія 0.4.2 позначала стару базу третьою версією, не додавши цієї колонки,
      // тож onUpgrade її минав, а всі правки треків падали.
      final cols = await customSelect('PRAGMA table_info(tracks)').get();
      if (!cols.any((c) => c.read<String>('name') == 'modified_at')) {
        await createMigrator().addColumn(tracks, tracks.modifiedAt);
      }
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
