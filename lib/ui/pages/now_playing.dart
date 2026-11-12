import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../analysis/dsp.dart';
import '../../core/paths.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../audio_panel.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/player_bar.dart';
import '../widgets/queue_panel.dart';
import '../widgets/visualizer.dart';

/// Повноекранний режим: велика обкладинка на розмитому фоні, візуалізатор,
/// праворуч — текст пісні або черга.
class NowPlayingView extends StatelessWidget {
  const NowPlayingView({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.library, app.nav, app.analyzer.analyzed]),
      builder: (context, _) {
        final c = context.c;
        final s = app.player.current;
        final coverPath = AppPaths.cover(s?.coverFile);
        final spec = s == null ? null : app.analyzer.spec(s);
        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: c.bg),
            if (coverPath != null)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 600),
                child: ImageFiltered(
                  key: ValueKey(coverPath),
                  imageFilter: ImageFilter.blur(sigmaX: 80, sigmaY: 80, tileMode: TileMode.decal),
                  child: Opacity(
                    opacity: 0.55,
                    child: Image.file(File(coverPath), fit: BoxFit.cover, cacheWidth: 200),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [c.bg.withValues(alpha: 0.35), c.bg.withValues(alpha: 0.85)],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 44),
              child: Row(
                children: [
                  Expanded(
                    child: s == null
                        ? const EmptyState(icon: Icons.music_off_rounded, title: 'Нічого не грає')
                        : LayoutBuilder(
                            builder: (context, cons) {
                              final reserved = spec != null ? 380.0 : 310.0;
                              final size = (cons.maxHeight - reserved)
                                  .clamp(160.0, 500.0)
                                  .clamp(0.0, cons.maxWidth - 80);
                              final width = (size + 120).clamp(420.0, 640.0);
                              final meta = [
                                if (s.bpm != null) '${s.bpm!.round()} BPM',
                                if (s.musicalKey != null) '${s.musicalKey} · ${camelotToName(s.musicalKey!)}',
                                s.format.toUpperCase(),
                              ].join('  ·  ');
                              return Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      decoration: const BoxDecoration(
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color(0x80000000),
                                            blurRadius: 60,
                                            offset: Offset(0, 20),
                                          ),
                                        ],
                                      ),
                                      child: Hero(
                                        tag: 'np-cover',
                                        child: Cover(
                                          s.coverFile,
                                          size: size,
                                          radius: 16,
                                          seed: s.album.isEmpty ? s.id : s.album,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 28),
                                    SizedBox(
                                      width: width,
                                      child: Column(
                                        children: [
                                          Text(
                                            s.title,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 28,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.6,
                                              color: c.text,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          GestureDetector(
                                            onTap: s.artist.isEmpty
                                                ? null
                                                : () => app.nav.go(ArtistRoute(s.artist)),
                                            child: Text(
                                              [displayArtist(s), if (s.album.isNotEmpty) s.album].join(' — '),
                                              textAlign: TextAlign.center,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 15, color: c.text2),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            meta,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              letterSpacing: 0.4,
                                              color: c.text3,
                                            ),
                                          ),
                                          const SizedBox(height: 18),
                                          const SeekBar(waveHeight: 40),
                                          const SizedBox(height: 12),
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              IconBtn(
                                                Icons.tune_rounded,
                                                size: 20,
                                                box: 40,
                                                tooltip: 'Звук',
                                                active: app.settings.eqEnabled,
                                                onTap: () => showAudioPanel(context),
                                              ),
                                              const SizedBox(width: 6),
                                              IconBtn(
                                                Icons.shuffle_rounded,
                                                size: 22,
                                                box: 44,
                                                active: app.player.shuffle,
                                                onTap: app.player.toggleShuffle,
                                              ),
                                              const SizedBox(width: 12),
                                              IconBtn(
                                                Icons.skip_previous_rounded,
                                                size: 34,
                                                box: 52,
                                                onTap: app.player.previous,
                                              ),
                                              const SizedBox(width: 12),
                                              PlayButton(
                                                playing: app.player.playing,
                                                onTap: app.player.playPause,
                                                size: 64,
                                              ),
                                              const SizedBox(width: 12),
                                              IconBtn(
                                                Icons.skip_next_rounded,
                                                size: 34,
                                                box: 52,
                                                onTap: app.player.hasNext ? app.player.next : null,
                                              ),
                                              const SizedBox(width: 12),
                                              RepeatButton(
                                                mode: app.player.repeat,
                                                onTap: app.player.cycleRepeat,
                                                size: 22,
                                              ),
                                              const SizedBox(width: 6),
                                              Builder(
                                                builder: (ctx) => IconBtn(
                                                  Icons.bedtime_outlined,
                                                  size: 20,
                                                  box: 40,
                                                  tooltip: 'Таймер сну',
                                                  active:
                                                      app.player.sleepAt != null ||
                                                      app.player.sleepAfterTrack,
                                                  onTap: () {
                                                    final box = ctx.findRenderObject() as RenderBox;
                                                    showSleepMenu(
                                                      ctx,
                                                      box.localToGlobal(box.size.topLeft(Offset.zero)),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (spec != null) ...[
                                            const SizedBox(height: 18),
                                            Visualizer(spec: spec, color: c.accent, height: 56),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  SizedBox(
                    width: 380,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Row(
                            children: [
                              _Tab(
                                'Текст',
                                app.nav.npTab == NowPlayingTab.lyrics,
                                () => app.nav.setNowPlayingTab(NowPlayingTab.lyrics),
                              ),
                              const SizedBox(width: 6),
                              _Tab(
                                'Черга',
                                app.nav.npTab == NowPlayingTab.queue,
                                () => app.nav.setNowPlayingTab(NowPlayingTab.queue),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: app.nav.npTab == NowPlayingTab.queue || s == null
                              ? const QueuePanel(transparent: true, showHeader: false)
                              : LyricsView(key: ValueKey('ly${s.id}'), song: s),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 52,
              left: 20,
              child: IconBtn(
                Icons.keyboard_arrow_down_rounded,
                size: 28,
                box: 44,
                tooltip: 'Згорнути (Esc)',
                onTap: () => app.nav.setNowPlaying(false),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.label, this.active, this.onTap);
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: active ? c.text.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: active ? c.text : c.text2),
          ),
        ),
      ),
    );
  }
}
