import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'atomic_file.dart';
import 'paths.dart';

enum AppThemeMode { dark, light, system }

/// Формат для завантажень за посиланням.
enum DownloadFormat {
  original('Оригінал (без конвертації)'),
  mp3('MP3 320 kbps'),
  opus('Opus'),
  flac('FLAC');

  const DownloadFormat(this.label);
  final String label;
}

class Settings extends ChangeNotifier {
  AppThemeMode themeMode = AppThemeMode.dark;
  bool accentFromCover = true;
  bool closeToTray = false;
  String? songsDir;
  DownloadFormat downloadFormat = DownloadFormat.original;
  DateTime? ytDlpUpdatedAt;

  // ---- Звук ----
  bool normalizeVolume = true;
  bool eqEnabled = false;
  List<double> eqGains = List.filled(10, 0.0);
  String eqPreset = 'Рівний';
  double speed = 1.0;
  bool keepPitch = true;

  // ---- Аналіз і онлайн-дані ----
  bool analyzeTracks = true;
  int analysisVersion = 0;
  bool waveformSeekbar = true;

  /// Відео в плеєрі замість обкладинки, якщо воно є.
  /// Відео вмикає сама людина: без цього його не шукаємо й не завантажуємо.
  bool showVideo = false;
  bool fetchLyrics = true;
  bool findReplacements = true;
  bool coversUpgraded = false;
  bool tintBackground = true;

  // ---- Інтеграції ----
  bool globalHotkeys = true;
  bool discordEnabled = false;

  // Вечірка з гостями (Party Mode).
  String partyName = 'Вечірка';
  bool partyHostApproval = false;
  int partyMaxPerGuest = 3;
  bool partyNoRepeats = true;
  List<String> partyBlocked = [];
  String discordAppId = '';

  // ---- Вікно ----
  List<double>? windowBounds; // x, y, w, h
  bool windowMaximized = false;
  List<double>? miniBounds;

  Future<void> load() async {
    final f = File(AppPaths.settingsFile());
    if (!await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      themeMode = AppThemeMode.values.asNameMap()[j['themeMode']] ?? themeMode;
      accentFromCover = j['accentFromCover'] as bool? ?? accentFromCover;
      closeToTray = j['closeToTray'] as bool? ?? closeToTray;
      songsDir = j['songsDir'] as String?;
      downloadFormat = DownloadFormat.values.asNameMap()[j['downloadFormat']] ?? downloadFormat;
      final u = j['ytDlpUpdatedAt'] as String?;
      ytDlpUpdatedAt = u == null ? null : DateTime.tryParse(u);
      normalizeVolume = j['normalizeVolume'] as bool? ?? normalizeVolume;
      eqEnabled = j['eqEnabled'] as bool? ?? eqEnabled;
      final g = (j['eqGains'] as List?)?.map((e) => (e as num).toDouble()).toList();
      if (g != null && g.length == 10) eqGains = g;
      eqPreset = j['eqPreset'] as String? ?? eqPreset;
      speed = (j['speed'] as num?)?.toDouble() ?? speed;
      keepPitch = j['keepPitch'] as bool? ?? keepPitch;
      analyzeTracks = j['analyzeTracks'] as bool? ?? analyzeTracks;
      analysisVersion = j['analysisVersion'] as int? ?? 0;
      waveformSeekbar = j['waveformSeekbar'] as bool? ?? waveformSeekbar;
      showVideo = j['videoOn'] as bool? ?? showVideo;
      fetchLyrics = j['fetchLyrics'] as bool? ?? fetchLyrics;
      findReplacements = j['findReplacements'] as bool? ?? findReplacements;
      coversUpgraded = j['coversUpgraded'] as bool? ?? coversUpgraded;
      tintBackground = j['tintBackground'] as bool? ?? tintBackground;
      globalHotkeys = j['globalHotkeys'] as bool? ?? globalHotkeys;
      discordEnabled = j['discordEnabled'] as bool? ?? discordEnabled;
      partyName = j['partyName'] as String? ?? partyName;
      partyHostApproval = j['partyHostApproval'] as bool? ?? partyHostApproval;
      partyMaxPerGuest = j['partyMaxPerGuest'] as int? ?? partyMaxPerGuest;
      partyNoRepeats = j['partyNoRepeats'] as bool? ?? partyNoRepeats;
      partyBlocked = (j['partyBlocked'] as List?)?.map((e) => '$e').toList() ?? partyBlocked;
      discordAppId = j['discordAppId'] as String? ?? discordAppId;
      windowBounds = (j['windowBounds'] as List?)?.map((e) => (e as num).toDouble()).toList();
      windowMaximized = j['windowMaximized'] as bool? ?? false;
      miniBounds = (j['miniBounds'] as List?)?.map((e) => (e as num).toDouble()).toList();
    } catch (e) {
      debugPrint('settings load failed: $e');
    }
  }

  Future<void> save() async {
    final j = {
      'themeMode': themeMode.name,
      'accentFromCover': accentFromCover,
      'closeToTray': closeToTray,
      'songsDir': songsDir,
      'downloadFormat': downloadFormat.name,
      'ytDlpUpdatedAt': ytDlpUpdatedAt?.toIso8601String(),
      'normalizeVolume': normalizeVolume,
      'eqEnabled': eqEnabled,
      'eqGains': eqGains,
      'eqPreset': eqPreset,
      'speed': speed,
      'keepPitch': keepPitch,
      'analyzeTracks': analyzeTracks,
      'analysisVersion': analysisVersion,
      'waveformSeekbar': waveformSeekbar,
      'videoOn': showVideo,
      'fetchLyrics': fetchLyrics,
      'findReplacements': findReplacements,
      'coversUpgraded': coversUpgraded,
      'tintBackground': tintBackground,
      'globalHotkeys': globalHotkeys,
      'discordEnabled': discordEnabled,
      'partyName': partyName,
      'partyHostApproval': partyHostApproval,
      'partyMaxPerGuest': partyMaxPerGuest,
      'partyNoRepeats': partyNoRepeats,
      'partyBlocked': partyBlocked,
      'discordAppId': discordAppId,
      'windowBounds': windowBounds,
      'windowMaximized': windowMaximized,
      'miniBounds': miniBounds,
    };
    final text = const JsonEncoder.withIndent('  ').convert(j);
    _writing = _writing.then((_) => writeAtomic(AppPaths.settingsFile(), text)).catchError((Object e) {
      debugPrint('settings save failed: $e');
    });
    await _writing;
  }

  Timer? _saveTimer;
  Future<void> _writing = Future.value();

  void update(void Function(Settings s) change) {
    change(this);
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), save);
  }
}
