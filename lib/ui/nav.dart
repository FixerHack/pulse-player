import 'package:flutter/foundation.dart';

enum NowPlayingTab { lyrics, queue }

sealed class AppRoute {
  const AppRoute();
}

class HomeRoute extends AppRoute {
  const HomeRoute();
}

class TracksRoute extends AppRoute {
  const TracksRoute();
}

class LikedRoute extends AppRoute {
  const LikedRoute();
}

class AlbumsRoute extends AppRoute {
  const AlbumsRoute();
}

class ArtistsRoute extends AppRoute {
  const ArtistsRoute();
}

class AlbumRoute extends AppRoute {
  const AlbumRoute(this.key);
  final String key;
}

class ArtistRoute extends AppRoute {
  const ArtistRoute(this.name);
  final String name;
}

class PlaylistRoute extends AppRoute {
  const PlaylistRoute(this.id);
  final int id;
}

class SmartPlaylistRoute extends AppRoute {
  const SmartPlaylistRoute(this.id);
  final int id;
}

class StatsRoute extends AppRoute {
  const StatsRoute();
}

class DuplicatesRoute extends AppRoute {
  const DuplicatesRoute();
}

/// Телефон: вкладка «Бібліотека» (списки, плейлисти, налаштування).
class LibraryHubRoute extends AppRoute {
  const LibraryHubRoute();
}

class SearchRoute extends AppRoute {
  const SearchRoute();
}

class SyncRoute extends AppRoute {
  const SyncRoute();
}

class LogRoute extends AppRoute {
  const LogRoute();
}

class DownloadsRoute extends AppRoute {
  const DownloadsRoute();
}

/// Party Mode: сети, вечірка з гостями, Soundboard.
class PartyRoute extends AppRoute {
  const PartyRoute();
}

/// Редактор сету.
class PartySetRoute extends AppRoute {
  const PartySetRoute(this.id);
  final String id;
}

/// Live-екран сету, що виконується.
class PartyLiveRoute extends AppRoute {
  const PartyLiveRoute();
}

class SettingsRoute extends AppRoute {
  const SettingsRoute();
}

/// Проста навігація з історією «назад».
class Nav extends ChangeNotifier {
  AppRoute current = const HomeRoute();
  final List<AppRoute> _history = [];

  String query = '';

  /// Вкладка пошуку: в інтернеті чи в бібліотеці.
  bool searchOnline = false;
  bool queueOpen = false;
  bool nowPlayingOpen = false;
  NowPlayingTab npTab = NowPlayingTab.lyrics;

  /// Посилання, яке треба підставити на сторінці завантажень.
  String? pendingUrl;

  /// Почати завантаження [pendingUrl] одразу.
  bool pendingStart = false;

  /// Зростає з кожним переходом — навіть на ту саму сторінку.
  int moves = 0;

  bool get canGoBack => _history.isNotEmpty;

  void go(AppRoute r) {
    nowPlayingOpen = false;
    moves++;
    if (_same(r, current)) {
      notifyListeners();
      return;
    }
    _history.add(current);
    if (_history.length > 50) _history.removeAt(0);
    current = r;
    notifyListeners();
  }

  void back() {
    if (_history.isEmpty) return;
    moves++;
    current = _history.removeLast();
    notifyListeners();
  }

  /// [navigate]: на комп'ютері пошук відкриває окрему сторінку; на телефоні він і так на своїй вкладці.
  void setQuery(String q, {bool navigate = true}) {
    query = q;
    if (!navigate) {
      notifyListeners();
      return;
    }
    if (q.trim().isNotEmpty && current is! SearchRoute) {
      go(const SearchRoute());
    } else if (q.trim().isEmpty && current is SearchRoute) {
      back();
    } else {
      notifyListeners();
    }
  }

  void setSearchOnline(bool v) {
    searchOnline = v;
    notifyListeners();
  }

  void toggleQueue() {
    queueOpen = !queueOpen;
    notifyListeners();
  }

  void setNowPlaying(bool v, {NowPlayingTab? tab}) {
    nowPlayingOpen = v;
    if (tab != null) npTab = tab;
    notifyListeners();
  }

  void setNowPlayingTab(NowPlayingTab t) {
    npTab = t;
    notifyListeners();
  }

  static bool _same(AppRoute a, AppRoute b) {
    if (a.runtimeType != b.runtimeType) return false;
    return switch ((a, b)) {
      (AlbumRoute x, AlbumRoute y) => x.key == y.key,
      (ArtistRoute x, ArtistRoute y) => x.name == y.name,
      (PlaylistRoute x, PlaylistRoute y) => x.id == y.id,
      (SmartPlaylistRoute x, SmartPlaylistRoute y) => x.id == y.id,
      (PartySetRoute x, PartySetRoute y) => x.id == y.id,
      _ => true,
    };
  }
}
