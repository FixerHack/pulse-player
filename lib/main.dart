// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/window_manager.dart';

import 'audio/android_audio.dart';
import 'core/android_glue.dart';
import 'core/platform.dart';
import 'core/settings.dart';
import 'core/system.dart';
import 'services.dart';
import 'ui/mini_player.dart';
import 'ui/mobile/mobile_shell.dart';
import 'ui/shell.dart';
import 'ui/shortcuts.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (isAndroid) {
    await app.init();
    // Фонове відтворення й керування зі шторки.
    await PulseAudioHandler.start(app.player, app.partyEngine);
    await AudioFocus(app.player, app.partyEngine).init().catchError((Object e) => debugPrint('audio session failed: $e'));
    runApp(const PulseApp());
    await AndroidGlue.init();
    return;
  }
  await windowManager.ensureInitialized();
  await app.init();

  const options = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(960, 620),
    center: true,
    title: 'Pulse',
    titleBarStyle: TitleBarStyle.hidden,
    backgroundColor: Color(0xFF0C0C0F),
  );
  windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.setPreventClose(true);
    await SystemIntegration.restoreBounds(app.settings);
    await windowManager.show();
    await windowManager.focus();
    // Інколи Flutter не отримує розмір, відновлений до показу вікна, і малює 1280×800,
    // розтягнуте на все вікно. «Поштовх» на 1 px змушує його перерахувати розмір.
    if (!await windowManager.isMaximized()) {
      final b = await windowManager.getBounds();
      await windowManager.setBounds(Rect.fromLTWH(b.left, b.top, b.width + 1, b.height));
      await windowManager.setBounds(b);
    }
  });

  runApp(const PulseApp());

  // «Відкрити за допомогою Pulse» / перетягування файлів на ярлик: імпорт і відтворення.
  await app.system.openFiles(args);
}

class PulseApp extends StatefulWidget {
  const PulseApp({super.key});

  @override
  State<PulseApp> createState() => _PulseAppState();
}

class _PulseAppState extends State<PulseApp> with WindowListener, TrayListener {
  @override
  void initState() {
    super.initState();
    if (!isDesktop) return;
    windowManager.addListener(this);
    app.system.onQuitRequest = _quit;
    trayManager.addListener(this);
    _initTray();
    app.player.addListener(_updateTrayTooltip);
  }

  @override
  void dispose() {
    if (isDesktop) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _initTray() async {
    try {
      final ico =
          '${File(Platform.resolvedExecutable).parent.path}\\data\\flutter_assets\\assets\\app_icon.ico';
      await trayManager.setIcon(ico);
      await trayManager.setToolTip('Pulse');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(label: 'Показати Pulse', onClick: (_) => _showWindow()),
            MenuItem.separator(),
            MenuItem(label: 'Відтворення / пауза', onClick: (_) => app.player.playPause()),
            MenuItem(label: 'Наступний трек', onClick: (_) => app.player.next()),
            MenuItem(label: 'Попередній трек', onClick: (_) => app.player.previous()),
            MenuItem.separator(),
            MenuItem(label: 'Вийти', onClick: (_) => _quit()),
          ],
        ),
      );
    } catch (e) {
      debugPrint('tray init failed: $e');
    }
  }

  String? _lastTip;
  void _updateTrayTooltip() {
    final s = app.player.current;
    final tip = s == null ? 'Pulse' : '${s.title} — ${s.artist.isEmpty ? 'Pulse' : s.artist}';
    if (tip == _lastTip) return;
    _lastTip = tip;
    // Windows обмежує підказку трею 127 символами.
    trayManager.setToolTip(tip.length > 120 ? '${tip.substring(0, 117)}…' : tip).catchError((_) {});
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.focus();
  }

  Future<void> _quit() async {
    await app.video.shutdown();
    await app.player.shutdown();
    await app.downloader.shutdown();
    await app.settings.save();
    try {
      await trayManager.destroy();
    } catch (_) {}
    // Дочекатися записів у базу: одразу після цього процес завершується.
    try {
      await app.library.db.close().timeout(const Duration(seconds: 3));
    } catch (_) {}
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onWindowClose() async {
    if (app.settings.closeToTray) {
      await windowManager.hide();
    } else {
      await _quit();
    }
  }

  @override
  void onTrayIconMouseDown() => _showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  /// Побудова теми дорога, а налаштування сповіщають часто — тримаємо останню готову.
  final _themes = <Brightness, (Color, ThemeData)>{};

  ThemeData _theme(Brightness b, Color accent) {
    final cached = _themes[b];
    if (cached != null && cached.$1 == accent) return cached.$2;
    final t = buildTheme(b, accent);
    _themes[b] = (accent, t);
    return t;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.accent]),
      builder: (context, _) {
        final accent = app.accent.color;
        final mode = app.settings.themeMode;
        return MaterialApp(
          title: 'Pulse',
          debugShowCheckedModeBanner: false,
          themeMode: switch (mode) {
            AppThemeMode.dark => ThemeMode.dark,
            AppThemeMode.light => ThemeMode.light,
            AppThemeMode.system => ThemeMode.system,
          },
          // Будуємо лише ту тему, яка потрібна.
          theme: _theme(mode == AppThemeMode.dark ? Brightness.dark : Brightness.light, accent),
          darkTheme: mode == AppThemeMode.light ? null : _theme(Brightness.dark, accent),
          // Плавна зміна кольору перебудовує весь інтерфейс щокадру — на телефоні міняємо одразу.
          themeAnimationDuration: isAndroid ? Duration.zero : const Duration(milliseconds: 400),
          home: isAndroid
              ? const MobileShell()
              : ListenableBuilder(
                  listenable: app.system,
                  builder: (context, _) => app.system.miniMode
                      ? CallbackShortcuts(
                          bindings: {
                            const SingleActivator(LogicalKeyboardKey.keyM, control: true): () =>
                                app.system.setMiniMode(false),
                            const NotTypingActivator(LogicalKeyboardKey.space, includeRepeats: false):
                                app.player.playPause,
                          },
                          child: const Focus(autofocus: true, child: MiniPlayer()),
                        )
                      : const Shell(),
                ),
        );
      },
    );
  }
}
