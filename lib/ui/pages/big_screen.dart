import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../party/guest_party.dart';
import '../../services.dart';
import '../theme.dart';
import '../widgets/blurred_cover.dart';
import '../widgets/common.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/party_widgets.dart';

/// Відкриває «Великий екран» на весь екран (для ТВ чи проєктора). Esc — вийти.
Future<void> openBigScreen(BuildContext context) async {
  if (isDesktop) await windowManager.setFullScreen(true);
  if (!context.mounted) return;
  await Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => const BigScreen(),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ),
  );
  if (isDesktop) await windowManager.setFullScreen(false);
}

class BigScreen extends StatelessWidget {
  const BigScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          listenable: Listenable.merge([app.player, app.partyEngine, app.guests, app.accent]),
          builder: (context, _) {
            final inSet = app.partyEngine.running;
            final Song? song = inSet ? app.partyEngine.currentSong : app.player.current;
            return Stack(
              fit: StackFit.expand,
              children: [
                _Backdrop(song: song),
                LayoutBuilder(
                  builder: (context, box) {
                    final scale = (box.maxHeight / 900).clamp(0.6, 1.6);
                    // Телефон вертикально: бічна колонка не вміщається.
                    final narrow = box.maxWidth < 600;
                    return Padding(
                      padding: EdgeInsets.all(48 * scale),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 5, child: _NowPlaying(song: song, scale: scale, inSet: inSet)),
                          if (!narrow) SizedBox(width: 48 * scale),
                          if (!inSet && song != null && (song.lyrics?.isNotEmpty ?? false) && box.maxWidth > 1100)
                            Expanded(
                              flex: 4,
                              child: Theme(
                                data: Theme.of(context).copyWith(
                                  extensions: [AppColors.dark(Colors.white)],
                                ),
                                child: LyricsView(song: song),
                              ),
                            ),
                          if (!narrow)
                            SizedBox(
                              width: (320 * scale).toDouble(),
                              child: SingleChildScrollView(child: _Side(scale: scale)),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: IconBtn(
                    Icons.close_rounded,
                    color: Colors.white54,
                    tooltip: 'Вийти (Esc)',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.song});
  final Song? song;

  @override
  Widget build(BuildContext context) {
    final accent = context.c.accent;
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color.lerp(accent, Colors.black, 0.55)!, Colors.black],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        BlurredCover(song?.coverFile, opacity: 0.55),
        Container(color: Colors.black.withValues(alpha: 0.35)),
      ],
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.song, required this.scale, required this.inSet});
  final Song? song;
  final double scale;
  final bool inSet;

  @override
  Widget build(BuildContext context) {
    final s = song;
    final name = app.guests.active ? app.guests.partyName : (inSet ? app.partyEngine.set?.name ?? 'Party Mode' : 'Pulse');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name.toUpperCase(),
          style: TextStyle(color: Colors.white60, fontSize: 18 * scale, letterSpacing: 3, fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        if (s != null) ...[
          LayoutBuilder(
            builder: (context, box) {
              // На невисокому екрані лишаємо місце для назви й смуги прогресу.
              final limit = (MediaQuery.sizeOf(context).height - 360 * scale).clamp(0.0, 520 * scale);
              final size = box.maxWidth.clamp(0.0, limit);
              return Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24 * scale),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 60, offset: Offset(0, 20))],
                ),
                child: Cover(s.coverFile, size: size, radius: 24 * scale, seed: s.id),
              );
            },
          ),
          SizedBox(height: 32 * scale),
          Text(
            s.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Colors.white, fontSize: 48 * scale, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -1),
          ),
          SizedBox(height: 8 * scale),
          Text(
            s.artist.isEmpty ? 'Невідомий виконавець' : s.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Colors.white70, fontSize: 26 * scale),
          ),
          SizedBox(height: 22 * scale),
          if (!inSet)
            ValueListenableBuilder<Duration>(
              valueListenable: app.player.positionNotifier,
              builder: (_, pos, _) {
                final d = app.player.duration.inMilliseconds > 0 ? app.player.duration : Duration(milliseconds: s.durationMs);
                return Row(
                  children: [
                    Text(formatDuration(pos), style: TextStyle(color: Colors.white60, fontSize: 16 * scale)),
                    SizedBox(width: 14 * scale),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: d.inMilliseconds == 0 ? 0 : (pos.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0),
                          minHeight: 6 * scale,
                          color: Colors.white,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    ),
                    SizedBox(width: 14 * scale),
                    Text(formatDuration(d), style: TextStyle(color: Colors.white60, fontSize: 16 * scale)),
                  ],
                );
              },
            ),
        ] else
          Text('Тиша… замовте перший трек!', style: TextStyle(color: Colors.white, fontSize: 44 * scale, fontWeight: FontWeight.w800)),
        const Spacer(),
      ],
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.scale});
  final double scale;

  @override
  Widget build(BuildContext context) {
    final g = app.guests;
    final byGuest = <int, String>{
      for (final r in g.requests)
        if (r.status == RequestStatus.queued) r.songId: r.guestName,
    };
    final upNext = app.partyEngine.running ? const <Song>[] : app.player.upNext.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (g.active && g.url != null) ...[
          Center(child: QrView(g.url!, size: 260 * scale)),
          SizedBox(height: 14 * scale),
          Center(
            child: Text(
              'Замовляй треки!',
              style: TextStyle(color: Colors.white, fontSize: 24 * scale, fontWeight: FontWeight.w800),
            ),
          ),
          Center(
            child: Text(
              g.url!.replaceFirst('http://', ''),
              style: TextStyle(color: Colors.white60, fontSize: 15 * scale),
            ),
          ),
          SizedBox(height: 28 * scale),
        ],
        if (upNext.isNotEmpty) ...[
          Text('ДАЛІ', style: TextStyle(color: Colors.white54, fontSize: 14 * scale, letterSpacing: 2, fontWeight: FontWeight.w700)),
          SizedBox(height: 10 * scale),
          for (final s in upNext)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 6 * scale),
              child: Row(
                children: [
                  Cover(s.coverFile, size: 44 * scale, radius: 8, seed: s.id),
                  SizedBox(width: 12 * scale),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 15 * scale, fontWeight: FontWeight.w600)),
                        Text(
                          byGuest[s.id] != null ? 'від ${byGuest[s.id]}' : s.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: byGuest[s.id] != null ? const Color(0xFFB9AEFF) : Colors.white54, fontSize: 13 * scale),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
