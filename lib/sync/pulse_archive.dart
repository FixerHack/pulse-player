import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../core/platform.dart';
import 'exchange.dart';

/// Архів Pulse (.pulse) — звичайний zip:
///   manifest.json   — треки, плейлисти, розумні плейлисти, історія, налаштування
///   songs/…         — самі треки (без перестиснення — вони вже стиснуті)
///   covers/…        — обкладинки
/// Імпорт не замінює бібліотеку, а зливається з нею (див. LibraryExchange.merge).
class PulseArchive {
  PulseArchive._();

  static const _ch = MethodChannel('pulse/android');

  /// Створює архів у [zipPath]. [withSongs] = false — лише плейлисти, статистика й налаштування.
  static Future<void> export(LibraryExchange ex, String zipPath, {bool withSongs = true}) async {
    final manifest = await ex.buildManifest(device: Platform.localHostname);
    final files = <List<String>>[]; // [шлях на диску, шлях в архіві]
    for (final t in (manifest['tracks'] as List).cast<Map>()) {
      if (withSongs) {
        final name = '${t['h']}.${t['ext']}';
        final f = AppPaths.song(name);
        if (File(f).existsSync()) files.add([f, 'songs/$name']);
      }
      final cover = t['cover'] as String?;
      final c = AppPaths.cover(cover);
      if (c != null && File(c).existsSync()) files.add([c, 'covers/$cover']);
    }
    if (!withSongs) manifest['songsIncluded'] = false;
    final manifestPath = p.join(AppPaths.temp.path, 'manifest.json');
    await File(manifestPath).writeAsString(jsonEncode(manifest));
    // Запис великих файлів — в окремому ізоляті, щоб інтерфейс не завмирав.
    await Isolate.run(() {
      final enc = ZipFileEncoder()..create(zipPath, level: ZipFileEncoder.store);
      enc.addFileSync(File(manifestPath), 'manifest.json');
      final added = <String>{};
      for (final f in files) {
        if (added.add(f[1])) enc.addFileSync(File(f[0]), f[1]);
      }
      enc.closeSync();
    });
    await File(manifestPath).delete();
  }

  /// Імпорт архіву: злиття з поточною бібліотекою.
  static Future<MergeStats> import(
    LibraryExchange ex,
    String zipPath, {
    bool applySettings = true,
    Progress? progress,
  }) async {
    final input = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final mf = archive.findFile('manifest.json');
      if (mf == null) throw const FormatException('Це не архів Pulse');
      final manifest = jsonDecode(utf8.decode(mf.content)) as Map<String, dynamic>;
      return await ex.merge(manifest, _ZipSource(archive), applySettings: applySettings, progress: progress);
    } finally {
      await input.close();
    }
  }

  /// Android: копіює готовий архів у загальні «Завантаження» телефона. Повертає, куди збережено.
  static Future<String> saveToDownloads(String path, String name) async {
    return await _ch.invokeMethod<String>('saveToDownloads', {'path': path, 'name': name}) ?? name;
  }

  static String suggestedName() {
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Pulse-${isAndroid ? 'phone' : 'pc'}-${d.year}-${two(d.month)}-${two(d.day)}.pulse';
  }
}

class _ZipSource implements FileSource {
  _ZipSource(this.archive);
  final Archive archive;

  Future<bool> _extract(String name, String dest) async {
    final f = archive.findFile(name);
    if (f == null) return false;
    final tmp = '$dest.part';
    final out = OutputFileStream(tmp);
    f.writeContent(out);
    await out.close();
    await File(tmp).rename(dest);
    return true;
  }

  @override
  Future<bool> fetchSong(String hash, String ext, String dest) => _extract('songs/$hash.$ext', dest);

  @override
  Future<bool> fetchCover(String name, String dest) => _extract('covers/$name', dest);
}
