import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_engine.dart';
import '../data/library.dart';
import '../import/importer.dart';
import 'settings.dart';

/// Глобальні гарячі клавіші, файли від другої копії застосунку,
/// збереження розміру вікна та міні-плеєр.
class SystemIntegration extends ChangeNotifier with WindowListener {
  SystemIntegration(this.player, this.library, this.importer, this.settings);
  final PlayerEngine player;
  final Library library;
  final Importer importer;
  final Settings settings;

  static const _ch = MethodChannel('pulse/system');

  /// Повне завершення застосунку (задає PulseApp: зберегти стан, прибрати трей, закрити вікно).
  Future<void> Function()? onQuitRequest;

  bool hotkeysActive = false;
  bool miniMode = false;
  Timer? _boundsTimer;

  static const miniSize = Size(380, 112);

  Future<void> init() async {
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'hotkey':
          _onHotkey(call.arguments as String);
        case 'openFiles':
          final files = (call.arguments as List).cast<String>();
          // Інсталятор просить завершитися перед оновленням.
          if (files.contains('--quit')) {
            await onQuitRequest?.call();
            return;
          }
          await openFiles(files);
          await windowManager.show();
          await windowManager.focus();
      }
    });
    settings.addListener(_syncHotkeys);
    await _syncHotkeys();
    windowManager.addListener(this);
  }

  Future<void> openFiles(List<String> paths) async {
    final files = paths.where((a) => File(a).existsSync() || Directory(a).existsSync()).toList();
    if (files.isEmpty) return;
    final r = await importer.importPaths(files);
    if (r.ids.isNotEmpty) await player.playSongs(r.ids);
  }

  bool? _lastHotkeys;
  Future<void> _syncHotkeys() async {
    if (_lastHotkeys == settings.globalHotkeys) return;
    _lastHotkeys = settings.globalHotkeys;
    try {
      hotkeysActive = await _ch.invokeMethod<bool>('setHotkeys', settings.globalHotkeys) ?? false;
    } on MissingPluginException {
      hotkeysActive = false;
    }
    notifyListeners();
  }

  void _onHotkey(String name) {
    switch (name) {
      case 'toggle':
        player.playPause();
      case 'next':
        player.next();
      case 'previous':
        player.previous();
      case 'volumeUp':
        player.setVolume(player.volume + 0.05);
      case 'volumeDown':
        player.setVolume(player.volume - 0.05);
      case 'like':
        final s = player.current;
        if (s != null) library.setLiked(s.id, !s.liked);
      case 'show':
        windowManager.show().then((_) => windowManager.focus());
    }
  }

  // ---------- Розмір і положення вікна ----------

  /// Відновлює збережені межі вікна (якщо вони на видимому екрані).
  static Future<void> restoreBounds(Settings s) async {
    final b = s.windowBounds;
    if (b != null && b.length == 4 && b[2] >= 960 && b[3] >= 620) {
      await windowManager.setBounds(Rect.fromLTWH(b[0], b[1], b[2], b[3]));
    }
    if (s.windowMaximized) await windowManager.maximize();
  }

  void _scheduleBoundsSave() {
    if (miniMode) return;
    _boundsTimer?.cancel();
    _boundsTimer = Timer(const Duration(milliseconds: 800), () async {
      final max = await windowManager.isMaximized();
      settings.windowMaximized = max;
      if (!max && !await windowManager.isMinimized()) {
        final r = await windowManager.getBounds();
        settings.windowBounds = [r.left, r.top, r.width, r.height];
      }
      await settings.save();
    });
  }

  @override
  void onWindowMoved() => _scheduleBoundsSave();
  @override
  void onWindowResized() => _scheduleBoundsSave();
  @override
  void onWindowMaximize() => _scheduleBoundsSave();
  @override
  void onWindowUnmaximize() => _scheduleBoundsSave();

  // ---------- Міні-плеєр ----------

  Future<void> setMiniMode(bool v) async {
    if (v == miniMode) return;
    if (v) {
      if (await windowManager.isMaximized()) await windowManager.unmaximize();
      final r = await windowManager.getBounds();
      settings.windowBounds = [r.left, r.top, r.width, r.height];
      miniMode = true;
      notifyListeners();
      await windowManager.setMinimumSize(miniSize);
      final m = settings.miniBounds;
      if (m != null && m.length == 2) {
        await windowManager.setBounds(Rect.fromLTWH(m[0], m[1], miniSize.width, miniSize.height));
      } else {
        await windowManager.setSize(miniSize);
        await windowManager.setAlignment(Alignment.bottomRight);
      }
      await windowManager.setResizable(false);
      await windowManager.setAlwaysOnTop(true);
    } else {
      final r = await windowManager.getBounds();
      settings.miniBounds = [r.left, r.top];
      miniMode = false;
      notifyListeners();
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setResizable(true);
      await windowManager.setMinimumSize(const Size(960, 620));
      final b = settings.windowBounds;
      if (b != null && b.length == 4) {
        await windowManager.setBounds(Rect.fromLTWH(b[0], b[1], b[2], b[3]));
      } else {
        await windowManager.setSize(const Size(1280, 800));
        await windowManager.center();
      }
    }
    await settings.save();
  }
}
