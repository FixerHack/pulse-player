import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../download/downloader.dart';
import '../import/importer.dart';
import '../services.dart';
import 'nav.dart';
import 'pages/party_editor.dart';
import 'pages/party_live.dart';
import 'pages/party_page.dart';
import 'pages/downloads_page.dart';
import 'pages/duplicates_page.dart';
import 'pages/library_pages.dart';
import 'pages/log_page.dart';
import 'pages/now_playing.dart';
import 'pages/settings_page.dart';
import 'pages/smart_page.dart';
import 'pages/stats_page.dart';
import 'pages/sync_page.dart';
import 'palette.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/player_bar.dart';
import 'widgets/queue_panel.dart';
import 'widgets/sidebar.dart';
import 'widgets/title_bar.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _searchFocus = FocusNode();
  final _search = TextEditingController();
  bool _dragging = false;

  static const sidebarWidth = 232.0;

  @override
  void initState() {
    super.initState();
    app.importer.addListener(_onImportDone);
  }

  @override
  void dispose() {
    app.importer.removeListener(_onImportDone);
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  dynamic _lastResult;
  void _onImportDone() {
    final r = app.importer.lastResult;
    if (r == null || identical(r, _lastResult) || app.importer.busy) return;
    _lastResult = r;
    final parts = <String>[
      if (r.added > 0) 'Додано: ${r.added}',
      if (r.duplicates > 0) 'вже були: ${r.duplicates}',
      if (r.failed > 0) 'помилки: ${r.failed}',
    ];
    if (parts.isEmpty) parts.add('Не знайдено аудіофайлів');
    toast(context, parts.join(' · '));
  }

  Future<void> _importPaths(List<String> paths) async {
    final r = await app.importer.importPaths(paths);
    // Якщо відкритий плейлист — додаємо нові треки і туди.
    final route = app.nav.current;
    if (route is PlaylistRoute && r.ids.isNotEmpty) {
      await app.library.addToPlaylist(route.id, r.ids);
    }
  }

  Future<void> _pickFiles() async {
    final files = await openFiles(
      acceptedTypeGroups: [XTypeGroup(label: 'Аудіо', extensions: supportedExtensions.toList())],
    );
    if (files.isNotEmpty) await _importPaths(files.map((f) => f.path).toList());
  }

  Future<void> _pickFolder() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Додати');
    if (dir != null) await _importPaths([dir]);
  }

  /// Де користувач востаннє клацнув — меню відкриваємо біля натиснутої кнопки.
  Offset _lastTap = const Offset(40, 600);

  Future<void> _showImportMenu() async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(_lastTap & const Size(1, 1), Offset.zero & overlay.size),
      items: const [
        PopupMenuItem(value: 'files', height: 38, child: Text('Файли…   (Ctrl+O)')),
        PopupMenuItem(value: 'folder', height: 38, child: Text('Папку…')),
        PopupMenuItem(value: 'url', height: 38, child: Text('За посиланням…')),
      ],
    );
    switch (v) {
      case 'files':
        _pickFiles();
      case 'folder':
        _pickFolder();
      case 'url':
        app.nav.go(const DownloadsRoute());
    }
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData('text/plain'))?.text?.trim();
    if (t != null && Downloader.looksLikeUrl(t)) {
      app.nav.pendingUrl = t;
      app.nav.go(const DownloadsRoute());
    }
  }

  bool get _typing {
    final f = FocusManager.instance.primaryFocus;
    return f?.context?.widget is EditableText;
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final p = app.player;
    return {
      const SingleActivator(LogicalKeyboardKey.space): () {
        if (!_typing) p.playPause();
      },
      const SingleActivator(LogicalKeyboardKey.mediaPlayPause): p.playPause,
      const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): p.next,
      const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): p.previous,
      const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () => p.setVolume(p.volume + 0.05),
      const SingleActivator(LogicalKeyboardKey.arrowDown, control: true): () => p.setVolume(p.volume - 0.05),
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
        app.nav.setNowPlaying(false);
        _searchFocus.requestFocus();
        _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
      },
      const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pickFiles,
      const SingleActivator(LogicalKeyboardKey.keyQ, control: true): app.nav.toggleQueue,
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => showCommandPalette(context),
      const SingleActivator(LogicalKeyboardKey.keyM, control: true): () => app.system.setMiniMode(true),
      const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => app.nav.setNowPlaying(
        !(app.nav.nowPlayingOpen && app.nav.npTab == NowPlayingTab.lyrics),
        tab: NowPlayingTab.lyrics,
      ),
      const SingleActivator(LogicalKeyboardKey.keyS, control: true): p.toggleShuffle,
      const SingleActivator(LogicalKeyboardKey.keyR, control: true): p.cycleRepeat,
      const SingleActivator(LogicalKeyboardKey.keyV, control: true): () {
        if (!_typing) _paste();
      },
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (app.nav.nowPlayingOpen) {
          app.nav.setNowPlaying(false);
        } else if (_searchFocus.hasFocus) {
          _search.clear();
          app.nav.setQuery('');
          _searchFocus.unfocus();
        }
      },
      const SingleActivator(LogicalKeyboardKey.browserBack): app.nav.back,
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): app.nav.back,
    };
  }

  Widget _page(AppRoute r) => switch (r) {
    HomeRoute() => HomePage(onImport: _showImportMenu),
    TracksRoute() => TracksPage(onImport: _showImportMenu),
    LikedRoute() => TracksPage(onImport: _showImportMenu, likedOnly: true),
    AlbumsRoute() => const AlbumsPage(),
    ArtistsRoute() => const ArtistsPage(),
    AlbumRoute(:final key) => AlbumPage(key: ValueKey('al$key'), albumKey: key),
    ArtistRoute(:final name) => ArtistPage(key: ValueKey('ar$name'), name: name),
    PlaylistRoute(:final id) => PlaylistPage(key: ValueKey('pl$id'), id: id),
    SearchRoute() => const SearchPage(),
    DownloadsRoute() => const DownloadsPage(),
    SettingsRoute() => const SettingsPage(),
    // Вкладка «Бібліотека» існує лише на телефоні; на комп'ютері її роль виконує бічна панель.
    LibraryHubRoute() => HomePage(onImport: _showImportMenu),
    SmartPlaylistRoute(:final id) => SmartPlaylistPage(key: ValueKey('sp$id'), id: id),
    StatsRoute() => const StatsPage(),
    DuplicatesRoute() => const DuplicatesPage(),
    SyncRoute() => const SyncPage(),
    LogRoute() => const LogPage(),
    PartyRoute() => const PartyPage(),
    PartySetRoute(:final id) => PartyEditorPage(key: ValueKey('ps$id'), id: id),
    PartyLiveRoute() => const PartyLivePage(),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) => _lastTap = e.position,
            child: DropTarget(
              onDragEntered: (_) => setState(() => _dragging = true),
              onDragExited: (_) => setState(() => _dragging = false),
              onDragDone: (d) {
                setState(() => _dragging = false);
                _importPaths(d.files.map((f) => f.path).toList());
              },
              child: Column(
                children: [
                  Expanded(
                    child: ListenableBuilder(
                      listenable: Listenable.merge([app.nav, app.settings]),
                      builder: (context, _) {
                        final nav = app.nav;
                        return Stack(
                          children: [
                            Row(
                              children: [
                                Sidebar(onImport: _showImportMenu),
                                Expanded(
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 600),
                                    // Легкий відтінок кольору обкладинки зверху — фон «живе» разом з музикою.
                                    decoration: BoxDecoration(
                                      gradient: app.settings.tintBackground
                                          ? LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              stops: const [0, 0.55],
                                              colors: [c.accent.withValues(alpha: 0.16), c.bg],
                                            )
                                          : null,
                                    ),
                                    child: Column(
                                      children: [
                                        const SizedBox(height: 44),
                                        Expanded(
                                          child: AnimatedSwitcher(
                                            duration: const Duration(milliseconds: 180),
                                            switchInCurve: Curves.easeOut,
                                            transitionBuilder: (child, a) => FadeTransition(
                                              opacity: a,
                                              child: SlideTransition(
                                                position: Tween(
                                                  begin: const Offset(0, 0.01),
                                                  end: Offset.zero,
                                                ).animate(a),
                                                child: child,
                                              ),
                                            ),
                                            child: KeyedSubtree(
                                              key: ValueKey(nav.current),
                                              child: _page(nav.current),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOut,
                                  child: nav.queueOpen && !nav.nowPlayingOpen
                                      ? Column(
                                          children: [
                                            Container(width: 340, height: 44, color: c.sidebar),
                                            const Expanded(child: QueuePanel()),
                                          ],
                                        )
                                      : const SizedBox(width: 0),
                                ),
                              ],
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                ignoring: !nav.nowPlayingOpen,
                                child: AnimatedOpacity(
                                  opacity: nav.nowPlayingOpen ? 1 : 0,
                                  duration: const Duration(milliseconds: 250),
                                  child: AnimatedSlide(
                                    offset: nav.nowPlayingOpen ? Offset.zero : const Offset(0, 0.04),
                                    duration: const Duration(milliseconds: 250),
                                    curve: Curves.easeOutCubic,
                                    child: nav.nowPlayingOpen ? const NowPlayingView() : const SizedBox(),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 0,
                              left: nav.nowPlayingOpen ? 0 : sidebarWidth,
                              right: 0,
                              child: TitleBar(searchFocus: _searchFocus, searchController: _search),
                            ),
                            // Перетягування заголовка над бічною панеллю.
                            if (!nav.nowPlayingOpen)
                              const Positioned(
                                top: 0,
                                left: 0,
                                width: sidebarWidth,
                                height: 44,
                                child: _DragArea(),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  const PlayerBar(),
                ],
              ),
            ),
          ),
        ),
      ),
    ).withDropOverlay(_dragging, c);
  }
}

class _DragArea extends StatelessWidget {
  const _DragArea();
  @override
  Widget build(BuildContext context) => const DragToMoveArea(child: SizedBox.expand());
}

extension on Widget {
  Widget withDropOverlay(bool show, AppColors c) => Stack(
    children: [
      this,
      if (show)
        Positioned.fill(
          child: IgnorePointer(
            child: Container(
              color: c.bg.withValues(alpha: 0.85),
              padding: const EdgeInsets.all(24),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: c.accent, width: 2),
                  borderRadius: BorderRadius.circular(20),
                  color: c.accent.withValues(alpha: 0.06),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.file_download_outlined, size: 56, color: c.accent),
                      const SizedBox(height: 12),
                      Text(
                        'Відпустіть, щоб додати в бібліотеку',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: c.text,
                          decoration: TextDecoration.none,
                          fontFamily: 'Segoe UI Variable Text',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Файли буде скопійовано в папку плеєра',
                        style: TextStyle(
                          fontSize: 13,
                          color: c.text2,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
