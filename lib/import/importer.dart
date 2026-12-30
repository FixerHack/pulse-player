import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../data/db.dart';
import '../data/library.dart';

const supportedExtensions = {
  'mp3',
  'wav',
  'flac',
  'ogg',
  'oga',
  'opus',
  'm4a',
  'mp4',
  'aac',
  'alac',
  'aif',
  'aiff',
  'wma',
  'webm',
  'mka',
  'ape',
  'wv',
};

bool isAudioFile(String path) =>
    supportedExtensions.contains(p.extension(path).replaceFirst('.', '').toLowerCase());

/// Метадані, які можна підставити замість тегів (наприклад, із сайту).
class MetadataOverride {
  MetadataOverride({this.title, this.artist, this.album, this.year, this.coverPath, this.source});
  final String? title, artist, album;
  final int? year;
  final String? coverPath;
  final String? source;
}

class ImportResult {
  int added = 0;
  int duplicates = 0;
  int failed = 0;
  final List<int> ids = [];
}

/// Результат обробки файлу в ізоляті (хеш + теги + обкладинка).
class _Probe {
  _Probe({
    required this.hash,
    required this.size,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.year,
    this.trackNo,
    this.discNo,
    this.durationMs,
    this.bitrate,
    this.sampleRate,
    this.cover,
    this.coverExt,
    this.lyrics,
  });
  final String hash;
  final int size;
  final String? title, artist, album, albumArtist, genre;
  final int? year, trackNo, discNo, durationMs, bitrate, sampleRate;
  final Uint8List? cover;
  final String? coverExt;
  final String? lyrics;
}

Future<_Probe> _probe(String path) async {
  final file = File(path);
  final size = await file.length();
  final digest = await sha1.bind(file.openRead()).first;
  String? title, artist, album, albumArtist, genre, coverExt, lyrics;
  int? year, trackNo, discNo, durationMs, bitrate, sampleRate;
  Uint8List? cover;
  try {
    final m = readMetadata(file, getImage: true);
    title = m.title;
    artist = m.artist;
    album = m.album;
    albumArtist = m.albumArtist;
    genre = m.genres.isNotEmpty ? m.genres.first : null;
    // Порожній тег року читається як 0.
    final y = m.year?.year ?? 0;
    year = y > 0 ? y : null;
    trackNo = m.trackNumber;
    discNo = m.discNumber;
    durationMs = m.duration?.inMilliseconds;
    bitrate = m.bitrate;
    sampleRate = m.sampleRate;
    lyrics = m.lyrics;
    if (m.pictures.isNotEmpty) {
      final pic = m.pictures.first;
      cover = pic.bytes;
      coverExt = pic.mimetype.contains('png') ? 'png' : 'jpg';
    }
  } catch (_) {
    // Формат без тегів або непідтримуваний читачем — не страшно.
  }
  return _Probe(
    hash: digest.toString(),
    size: size,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: genre,
    year: year,
    trackNo: trackNo,
    discNo: discNo,
    durationMs: durationMs,
    bitrate: bitrate,
    sampleRate: sampleRate,
    cover: cover,
    coverExt: coverExt,
    lyrics: lyrics,
  );
}

String? _clean(String? s) {
  final t = s?.replaceAll('\u0000', '').trim();
  return (t == null || t.isEmpty) ? null : t;
}

/// Імпорт файлів: копіює їх у папку songs, читає теги, зберігає обкладинку.
class Importer extends ChangeNotifier {
  Importer(this.library);
  final Library library;

  bool busy = false;
  int total = 0;
  int done = 0;
  String current = '';
  ImportResult? lastResult;

  /// Розгортає папки рекурсивно й лишає тільки аудіофайли.
  static Future<List<String>> expand(List<String> paths, {bool sort = true}) async {
    final out = <String>[];
    for (final path in paths) {
      final type = await FileSystemEntity.type(path);
      if (type == FileSystemEntityType.directory) {
        await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
          if (e is File && isAudioFile(e.path)) out.add(e.path);
        }
      } else if (type == FileSystemEntityType.file && isAudioFile(path)) {
        out.add(path);
      }
    }
    if (sort) out.sort();
    return out;
  }

  Future<void> _chain = Future.value();

  /// Імпорти виконуються по черзі, навіть якщо користувач кинув кілька пачок файлів.
  Future<ImportResult> importPaths(List<String> paths, {bool keepOrder = false}) {
    final f = _chain.then((_) => _run(paths, keepOrder));
    _chain = f.then((_) {}, onError: (_) {});
    return f;
  }

  Future<ImportResult> _run(List<String> paths, bool keepOrder) async {
    final files = await expand(paths, sort: !keepOrder);
    final result = ImportResult();
    if (files.isEmpty) {
      lastResult = result;
      notifyListeners();
      return result;
    }
    busy = true;
    total = files.length;
    done = 0;
    notifyListeners();
    for (final f in files) {
      current = p.basename(f);
      notifyListeners();
      final id = await _importOne(f, result);
      if (id != null) result.ids.add(id);
      done++;
      notifyListeners();
    }
    _finish(result);
    return result;
  }

  /// Імпорт одного файлу з підставленими метаданими (для завантажень).
  Future<int?> importWithOverride(String path, MetadataOverride o) async {
    final r = ImportResult();
    return _importOne(path, r, override: o);
  }

  void _finish(ImportResult r) {
    busy = false;
    total = 0;
    done = 0;
    current = '';
    lastResult = r;
    notifyListeners();
  }

  Future<int?> _importOne(String path, ImportResult r, {MetadataOverride? override}) async {
    try {
      final probe = await Isolate.run(() => _probe(path));
      final existing = library.songByHash(probe.hash);
      if (existing != null) {
        r.duplicates++;
        return existing.id;
      }
      final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
      final fileName = '${probe.hash}.$ext';
      final dest = File(AppPaths.song(fileName));
      if (!await dest.exists()) await File(path).copy(dest.path);

      String? coverFile;
      if (override?.coverPath != null && await File(override!.coverPath!).exists()) {
        final cext = p.extension(override.coverPath!).replaceFirst('.', '').toLowerCase();
        coverFile = '${probe.hash}.$cext';
        await File(override.coverPath!).copy(AppPaths.cover(coverFile)!);
      } else if (probe.cover != null) {
        coverFile = '${probe.hash}.${probe.coverExt}';
        await File(AppPaths.cover(coverFile)!).writeAsBytes(probe.cover!);
      }

      final title = _clean(override?.title) ?? _clean(probe.title) ?? p.basenameWithoutExtension(path);
      final id = await library.insertSong(
        TracksCompanion.insert(
          title: title,
          artist: Value(_clean(override?.artist) ?? _clean(probe.artist) ?? ''),
          album: Value(_clean(override?.album) ?? _clean(probe.album) ?? ''),
          albumArtist: Value(_clean(probe.albumArtist) ?? ''),
          genre: Value(_clean(probe.genre) ?? ''),
          year: Value(override?.year ?? probe.year),
          trackNo: Value(probe.trackNo),
          discNo: Value(probe.discNo),
          durationMs: Value(probe.durationMs ?? 0),
          fileName: fileName,
          fileHash: probe.hash,
          fileSize: probe.size,
          format: ext,
          bitrate: Value(probe.bitrate),
          sampleRate: Value(probe.sampleRate),
          coverFile: Value(coverFile),
          source: Value(override?.source ?? path),
          lyrics: Value(_clean(probe.lyrics)),
          addedAt: DateTime.now(),
        ),
      );
      r.added++;
      return id;
    } catch (e, st) {
      debugPrint('import failed $path: $e\n$st');
      r.failed++;
      return null;
    }
  }
}
