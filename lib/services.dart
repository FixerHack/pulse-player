import 'package:flutter/foundation.dart';

import 'analysis/analyzer.dart';
import 'audio/player_engine.dart';
import 'audio/smtc.dart';
import 'core/log.dart';
import 'core/paths.dart';
import 'core/platform.dart';
import 'core/settings.dart';
import 'core/system.dart';
import 'data/db.dart';
import 'data/library.dart';
import 'download/downloader.dart';
import 'download/tools.dart';
import 'import/importer.dart';
import 'online/discord.dart';
import 'online/online.dart';
import 'party/guest_party.dart';
import 'party/party_engine.dart';
import 'party/party_set.dart';
import 'sync/exchange.dart';
import 'sync/sync_service.dart';
import 'ui/accent.dart';
import 'ui/nav.dart';
import 'video/video_service.dart';

/// Усі сервіси застосунку. Створюються один раз при старті.
class Services {
  late final Settings settings;
  late final AppDatabase db;
  late final Library library;
  late final Importer importer;
  late final PlayerEngine player;
  late final Smtc smtc;
  late final ToolsManager tools;
  late final Downloader downloader;
  late final AccentController accent;
  late final Analyzer analyzer;
  late final OnlineService online;
  late final VideoService video;
  late final SystemIntegration system;
  late final DiscordPresence discord;
  late final LibraryExchange exchange;
  late final SyncService sync;
  late final PartyStore party;
  late final PartyEngine partyEngine;
  late final GuestParty guests;
  final nav = Nav();

  Future<void> init() async {
    await AppPaths.init();
    await AppLog.instance.init();
    final sw = Stopwatch()..start();
    void step(String s) => AppLog.i('init', '$s · ${sw.elapsedMilliseconds} мс');
    settings = Settings();
    await settings.load();
    if (settings.songsDir != null) await AppPaths.setSongsDir(settings.songsDir!);
    db = AppDatabase();
    library = Library(db);
    await library.init();
    step('бібліотека');
    await library.seedSmartPlaylists();
    importer = Importer(library);
    player = PlayerEngine(library, settings);
    await player.init();
    step('плеєр');
    smtc = Smtc(player)..init();
    tools = ToolsManager(settings);
    downloader = Downloader(tools, importer, library, settings)..inUse = player.isLoaded;
    accent = AccentController(player, settings);
    if (settings.analysisVersion < Analyzer.version) {
      await library.resetAnalysis();
      settings.update((s) => s.analysisVersion = Analyzer.version);
    }
    analyzer = Analyzer(library, tools, settings)..paused = () => downloader.busy;
    downloader.addListener(() {
      if (!downloader.busy) analyzer.kick();
    });
    online = OnlineService(library, settings);
    video = VideoService(player, settings, tools);
    system = SystemIntegration(player, library, importer, settings);
    discord = DiscordPresence(player, settings);
    exchange = LibraryExchange(library, settings);
    sync = SyncService(exchange);
    party = PartyStore(library);
    await party.init().catchError((Object e) => AppLog.e('party', 'init: $e'));
    step('сети й звуки');
    partyEngine = PartyEngine(party, player);
    await partyEngine.init();
    step('рушій сетів');
    guests = GuestParty(library, player, settings);
    // Гарячі клавіші, вікно, Discord — лише на комп'ютері.
    if (isDesktop) {
      await system.init();
      discord.init();
    }
    step('системна інтеграція');

    // Поточний трек аналізуємо першим — щоб одразу з'явилася хвиля.
    player.addListener(() {
      final s = player.current;
      if (s != null && s.analyzedAt == null) analyzer.prioritize(s.id);
    });
    // Після встановлення ffmpeg аналіз запускається сам.
    tools.addListener(() {
      if (tools.hasFfmpeg) analyzer.prioritize(player.current?.id ?? -1);
    });
    analyzer.prioritize(player.current?.id ?? -1);

    // Без ffmpeg немає хвилі, візуалізатора, BPM і вирівнювання гучності — докачуємо сам.
    if (settings.analyzeTracks && !tools.hasFfmpeg) {
      tools.ensureFfmpeg().catchError((Object e) => debugPrint('ffmpeg install failed: $e'));
    }
    // Одноразово замінюємо дрібні мініатюри YouTube на якісні обкладинки.
    if (!settings.coversUpgraded) {
      // Не одразу: на старті важливіші плавний інтерфейс і звук.
      Future<int>.delayed(const Duration(seconds: 20), online.upgradeYoutubeCovers)
          // Без мережі спробуємо наступного запуску.
          .then((n) {
            if (n > 0 || online.coversReached) settings.update((s) => s.coversUpgraded = true);
          })
          .catchError((Object e) => debugPrint('cover upgrade failed: $e'));
    }
  }
}

final app = Services();
