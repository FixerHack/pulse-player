import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/android_glue.dart';
import '../../core/format.dart';
import '../../data/library.dart';
import '../../import/importer.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../pages/artist_page.dart';
import '../pages/party_editor.dart';
import '../pages/party_live.dart';
import '../pages/party_page.dart';
import '../pages/downloads_page.dart';
import '../pages/duplicates_page.dart';
import '../pages/library_pages.dart';
import '../pages/log_page.dart';
import '../pages/settings_page.dart';
import '../pages/smart_page.dart';
import '../pages/stats_page.dart';
import '../pages/sync_page.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/select.dart';
import '../widgets/track_actions.dart';
import 'mobile_now_playing.dart';

/// Телефонна оболонка: сторінка, міні-плеєр і нижня навігація.
class MobileShell extends StatefulWidget {
  const MobileShell({super.key});

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  AppRoute? _pageFor;
  Widget? _cached;
  int _moves = app.nav.moves;

  @override
  void initState() {
    super.initState();
    app.nav.addListener(_onNav);
  }

  @override
  void dispose() {
    app.nav.removeListener(_onNav);
    super.dispose();
  }

  /// Перехід міг статися з повноекранного плеєра — закриваємо все, що лежить поверх сторінки.
  void _onNav() {
    if (_moves == app.nav.moves) return;
    _moves = app.nav.moves;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Той самий екземпляр віджета — Flutter не перебудовує сторінку, коли змінилося щось інше.
  Widget _currentPage(BuildContext context, AppRoute r) {
    if (!identical(r, _pageFor)) {
      _pageFor = r;
      _cached = KeyedSubtree(
        key: ValueKey(r),
        child: RepaintBoundary(child: _page(context, r)),
      );
    }
    return _cached!;
  }

  static int _tabOf(AppRoute r) => switch (r) {
    HomeRoute() => 0,
    SearchRoute() => 1,
    DownloadsRoute() => 3,
    _ => 2,
  };

  static const _roots = <AppRoute>[HomeRoute(), SearchRoute(), LibraryHubRoute(), DownloadsRoute()];

  Widget _page(BuildContext context, AppRoute r) => switch (r) {
    HomeRoute() => HomePage(onImport: () => showImportSheet(context)),
    SearchRoute() => const _MobileSearch(),
    LibraryHubRoute() => const _LibraryHub(),
    TracksRoute() => TracksPage(onImport: () => showImportSheet(context)),
    LikedRoute() => TracksPage(onImport: () => showImportSheet(context), likedOnly: true),
    AlbumsRoute() => const AlbumsPage(),
    ArtistsRoute() => const ArtistsPage(),
    AlbumRoute(:final key) => AlbumPage(key: ValueKey('al$key'), albumKey: key),
    ArtistRoute(:final name) => ArtistPage(key: ValueKey('ar$name'), name: name),
    PlaylistRoute(:final id) => PlaylistPage(key: ValueKey('pl$id'), id: id),
    SmartPlaylistRoute(:final id) => SmartPlaylistPage(key: ValueKey('sp$id'), id: id),
    DownloadsRoute() => const DownloadsPage(),
    SettingsRoute() => const SettingsPage(),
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
    return ListenableBuilder(
      listenable: Listenable.merge([app.nav, app.settings]),
      builder: (context, _) {
        final c = context.c;
        final nav = app.nav;
        final tab = _tabOf(nav.current);
        final atRoot = nav.current is HomeRoute;
        return PopScope(
          // Системна кнопка «Назад»: спершу історія сторінок, потім — на Головну, і лише тоді вихід.
          canPop: atRoot && !nav.canGoBack,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (nav.canGoBack) {
              nav.back();
            } else {
              nav.go(const HomeRoute());
            }
          },
          child: Scaffold(
            backgroundColor: c.bg,
            body: AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              decoration: BoxDecoration(
                gradient: app.settings.tintBackground
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0, 0.45],
                        colors: [c.accent.withValues(alpha: 0.16), c.bg],
                      )
                    : null,
              ),
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    if (nav.canGoBack && !_roots.any((r) => r.runtimeType == nav.current.runtimeType))
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4, top: 4),
                          child: IconBtn(Icons.arrow_back_rounded, size: 22, box: 44, onTap: nav.back),
                        ),
                      ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: _currentPage(context, nav.current),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MobileMiniPlayer(),
                NavigationBar(
                  height: 64,
                  backgroundColor: c.sidebar,
                  indicatorColor: c.accent.withValues(alpha: 0.22),
                  selectedIndex: tab,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  onDestinationSelected: (i) => nav.go(_roots[i]),
                  destinations: [
                    const NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: 'Головна',
                    ),
                    const NavigationDestination(icon: Icon(Icons.search_rounded), label: 'Пошук'),
                    const NavigationDestination(
                      icon: Icon(Icons.library_music_outlined),
                      selectedIcon: Icon(Icons.library_music_rounded),
                      label: 'Бібліотека',
                    ),
                    NavigationDestination(
                      icon: Select<int>(
                        listenable: app.downloader,
                        selector: () => app.downloader.activeCount,
                        builder: (_, n) => Badge(
                          isLabelVisible: n > 0,
                          label: Text('$n'),
                          child: const Icon(Icons.download_outlined),
                        ),
                      ),
                      selectedIcon: const Icon(Icons.download_rounded),
                      label: 'Завантаження',
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Додавання музики на телефоні.
Future<void> showImportSheet(BuildContext context) => showActions(context, Offset.zero, [
  MenuAction(Icons.phone_android_rounded, 'Уся музика з телефону', () async {
    toast(context, 'Шукаю музику на телефоні…');
    final r = await AndroidGlue.importDeviceMusic();
    if (!context.mounted) return;
    toast(context, r == null ? 'Немає доступу до музики' : 'Додано: ${r.added} · уже були: ${r.duplicates}');
  }),
  MenuAction(Icons.audio_file_outlined, 'Вибрати файли…', () async {
    final files = await openFiles(
      acceptedTypeGroups: [XTypeGroup(label: 'Аудіо', extensions: supportedExtensions.toList())],
    );
    if (files.isNotEmpty) await app.importer.importPaths(files.map((f) => f.path).toList());
  }),
  MenuAction(Icons.link_rounded, 'За посиланням…', () => app.nav.go(const DownloadsRoute())),
]);

/// Міні-плеєр над навігацією: тап — повноекранний плеєр, свайп убік — наступний/попередній.
class MobileMiniPlayer extends StatelessWidget {
  const MobileMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.library]),
      builder: (context, _) {
        final c = context.c;
        final p = app.player;
        final s = p.current;
        if (s == null) return const SizedBox.shrink();
        return GestureDetector(
          onTap: () => openMobileNowPlaying(context),
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -300) openMobileNowPlaying(context);
          },
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v < -300) p.next();
            if (v > 300) p.previous();
          },
          child: Container(
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            decoration: BoxDecoration(
              color: Color.alphaBlend(c.accent.withValues(alpha: 0.14), c.surface2),
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 60,
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      Hero(
                        tag: 'm-cover',
                        child: Cover(
                          s.coverFile,
                          size: 44,
                          radius: 6,
                          seed: s.album.isEmpty ? s.id : s.album,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text),
                            ),
                            Text(
                              displayArtist(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: c.text2),
                            ),
                          ],
                        ),
                      ),
                      IconBtn(
                        s.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        size: 20,
                        box: 40,
                        color: s.liked ? c.accent : null,
                        onTap: () => app.library.setLiked(s.id, !s.liked),
                      ),
                      IconBtn(
                        p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        size: 30,
                        box: 44,
                        color: c.text,
                        onTap: p.playPause,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
                // Тонка смужка прогресу внизу.
                RepaintBoundary(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: p.positionNotifier,
                    builder: (context, pos, _) {
                      final total = p.duration.inMilliseconds > 0 ? p.duration.inMilliseconds : s.durationMs;
                      return LinearProgressIndicator(
                        value: total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0,
                        minHeight: 2,
                        color: c.text,
                        backgroundColor: c.text3.withValues(alpha: 0.2),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Вкладка «Пошук»: поле зверху, результати (бібліотека / інтернет) нижче.
class _MobileSearch extends StatefulWidget {
  const _MobileSearch();

  @override
  State<_MobileSearch> createState() => _MobileSearchState();
}

class _MobileSearchState extends State<_MobileSearch> {
  late final _ctl = TextEditingController(text: app.nav.query);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _ctl,
            textInputAction: TextInputAction.search,
            onChanged: (v) => app.nav.setQuery(v, navigate: false),
            style: TextStyle(fontSize: 16, color: c.text),
            decoration: InputDecoration(
              hintText: 'Треки, виконавці, альбоми — і в інтернеті',
              prefixIcon: Icon(Icons.search_rounded, color: c.text3),
              suffixIcon: ValueListenableBuilder(
                valueListenable: _ctl,
                builder: (_, v, _) => v.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconBtn(
                        Icons.close_rounded,
                        size: 18,
                        onTap: () {
                          _ctl.clear();
                          app.nav.setQuery('', navigate: false);
                        },
                      ),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        Expanded(
          child: Select<bool>(
            listenable: app.nav,
            selector: () => app.nav.query.trim().isEmpty,
            builder: (context, empty) => empty
                ? const EmptyState(
                    icon: Icons.manage_search_rounded,
                    title: 'Що послухаємо?',
                    text: 'Шукайте у своїй бібліотеці, на YouTube Music і SoundCloud.\nЗнайдене онлайн качається одним дотиком.',
                  )
                : const SearchPage(),
          ),
        ),
      ],
    );
  }
}

/// Вкладка «Бібліотека»: розділи, плейлисти, налаштування.
class _LibraryHub extends StatelessWidget {
  const _LibraryHub();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final c = context.c;
        final lib = app.library;
        Widget tile(IconData icon, String title, String? sub, VoidCallback onTap) => ListTile(
          leading: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: c.accent),
          ),
          title: Text(
            title,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text),
          ),
          subtitle: sub == null ? null : Text(sub, style: TextStyle(fontSize: 12.5, color: c.text2)),
          onTap: onTap,
        );
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            PageTitle(
              'Бібліотека',
              subtitle: tracksCount(lib.songs.length),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconBtn(Icons.add_rounded, size: 24, box: 44, onTap: () => showImportSheet(context)),
                  IconBtn(
                    Icons.settings_outlined,
                    size: 22,
                    box: 44,
                    onTap: () => app.nav.go(const SettingsRoute()),
                  ),
                ],
              ),
            ),
            tile(
              Icons.music_note_rounded,
              'Треки',
              tracksCount(lib.songs.length),
              () => app.nav.go(const TracksRoute()),
            ),
            tile(
              Icons.favorite_rounded,
              'Улюблені',
              tracksCount(lib.songs.where((s) => s.liked).length),
              () => app.nav.go(const LikedRoute()),
            ),
            tile(
              Icons.album_rounded,
              'Альбоми',
              '${lib.albums.length}',
              () => app.nav.go(const AlbumsRoute()),
            ),
            tile(
              Icons.person_rounded,
              'Виконавці',
              '${lib.artists.length}',
              () => app.nav.go(const ArtistsRoute()),
            ),
            tile(Icons.insights_rounded, 'Статистика', null, () => app.nav.go(const StatsRoute())),
            tile(
              Icons.celebration_rounded,
              'Party Mode',
              'Сети, спільна черга для гостей, Soundboard',
              () => app.nav.go(app.partyEngine.running ? const PartyLiveRoute() : const PartyRoute()),
            ),
            tile(
              Icons.sync_rounded,
              'Синхронізація й архів',
              'З комп\x27ютером по Wi-Fi або файлом .pulse',
              () => app.nav.go(const SyncRoute()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 8, 4),
              child: Row(
                children: [
                  Text(
                    'Плейлисти',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
                  ),
                  const Spacer(),
                  IconBtn(
                    Icons.add_rounded,
                    size: 24,
                    box: 44,
                    onTap: () => showActions(context, Offset.zero, [
                      MenuAction(Icons.queue_music_rounded, 'Новий плейлист', () async {
                        final name = await promptText(
                          context,
                          title: 'Новий плейлист',
                          hint: 'Назва',
                          action: 'Створити',
                        );
                        if (name == null) return;
                        final id = await app.library.createPlaylist(name);
                        app.nav.go(PlaylistRoute(id));
                      }),
                      MenuAction(
                        Icons.auto_awesome_rounded,
                        'Новий розумний плейлист…',
                        () => editSmartPlaylist(context, null),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
            for (final sp in lib.smartPlaylists)
              ListTile(
                leading: PlaylistMosaic(songs: lib.smartSongs(sp), size: 48),
                title: Text(sp.name, style: TextStyle(color: c.text)),
                subtitle: Text('Розумний', style: TextStyle(fontSize: 12.5, color: c.text2)),
                onTap: () => app.nav.go(SmartPlaylistRoute(sp.id)),
              ),
            for (final pl in lib.playlists)
              ListTile(
                leading: PlaylistMosaic(songs: lib.playlistSongs(pl.id), size: 48),
                title: Text(pl.name, style: TextStyle(color: c.text)),
                subtitle: Text(
                  tracksCount(lib.entries[pl.id]?.length ?? 0),
                  style: TextStyle(fontSize: 12.5, color: c.text2),
                ),
                onTap: () => app.nav.go(PlaylistRoute(pl.id)),
              ),
          ],
        );
      },
    );
  }
}
