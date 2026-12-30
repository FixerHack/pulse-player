import 'dart:math';

import 'package:flutter/material.dart';

import '../../analysis/dsp.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../audio_panel.dart';
import '../pages/artist_page.dart';
import '../theme.dart';
import '../widgets/blurred_cover.dart';
import '../widgets/common.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/player_bar.dart';
import '../widgets/queue_panel.dart';
import '../widgets/track_actions.dart';
import '../widgets/video_stage.dart';
import '../widgets/visualizer.dart';

/// Відкриває повноекранний плеєр (виїжджає знизу).
Future<void> openMobileNowPlaying(BuildContext context) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => const MobileNowPlaying(),
    transitionsBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ),
);

class MobileNowPlaying extends StatelessWidget {
  const MobileNowPlaying({super.key});

  Future<void> _sheet(BuildContext context, Widget Function(BuildContext) builder) => showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: context.c.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SizedBox(height: MediaQuery.sizeOf(ctx).height * 0.85, child: builder(ctx)),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.library, app.analyzer.analyzed, app.settings]),
      builder: (context, _) {
        final c = context.c;
        final p = app.player;
        final s = p.current;
        if (s == null) {
          // Трек зник (наприклад, видалили) — закриваємо плеєр.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
          });
          return Scaffold(backgroundColor: c.bg);
        }
        final spec = app.analyzer.spec(s);
        final screen = MediaQuery.sizeOf(context);
        final safe = MediaQuery.paddingOf(context);
        // Решта елементів займає близько 400 dp (більше — з великим шрифтом):
        // на невисоких екранах зменшуємо обкладинку.
        final height = screen.height - safe.vertical;
        final extraText = max(0.0, MediaQuery.textScalerOf(context).scale(14) / 14 - 1) * 80;
        final free = height - extraText - (spec != null ? 420 : 370);
        // Зовсім низько (екран повернуто або розділено) — інша розкладка.
        final low = free < 120;
        final wide = low && screen.width > screen.height;
        final showSpec = spec != null && !wide;
        final areaWidth = screen.width - safe.horizontal - 48;
        final stageWidth = wide ? (areaWidth - 24) / 2 : areaWidth;
        final coverSize = min(stageWidth, wide ? height - 56 : max(120.0, free)).clamp(80.0, 460.0);
        final meta = [
          if (s.bpm != null) '${s.bpm!.round()} BPM',
          if (s.musicalKey != null) '${s.musicalKey} · ${camelotToName(s.musicalKey!)}',
          s.format.toUpperCase(),
        ].join('  ·  ');
        final topBar = Row(
          children: [
            IconBtn(
              Icons.keyboard_arrow_down_rounded,
              size: 30,
              box: 44,
              onTap: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: Text(
                s.album.isEmpty ? 'Зараз грає' : s.album,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text2),
              ),
            ),
            IconBtn(
              Icons.more_vert_rounded,
              size: 22,
              box: 44,
              onTap: () => showTrackMenu(context, Offset.zero, [s]),
            ),
          ],
        );
        final stage = VideoStage(
          size: coverSize,
          maxWidth: stageWidth,
          child: Hero(
            tag: 'm-cover',
            child: Container(
              decoration: const BoxDecoration(
                boxShadow: [BoxShadow(color: Color(0x80000000), blurRadius: 40, offset: Offset(0, 16))],
              ),
              child: Cover(s.coverFile, size: coverSize, radius: 14, seed: s.album.isEmpty ? s.id : s.album),
            ),
          ),
        );
        final controls = <Widget>[
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: c.text),
                    ),
                    const SizedBox(height: 2),
                    GestureDetector(
                      onTap: s.artist.isEmpty
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              openArtist(context, s.artist);
                            },
                      child: Text(
                        displayArtist(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, color: c.text2),
                      ),
                    ),
                  ],
                ),
              ),
              IconBtn(
                s.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 26,
                box: 48,
                color: s.liked ? c.accent : null,
                onTap: () => app.library.setLiked(s.id, !s.liked),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(meta, style: TextStyle(fontSize: 11.5, letterSpacing: 0.4, color: c.text3)),
            ),
          ),
          const SizedBox(height: 14),
          const SeekBar(waveHeight: 44),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconBtn(Icons.shuffle_rounded, size: 24, box: 48, active: p.shuffle, onTap: p.toggleShuffle),
              IconBtn(Icons.skip_previous_rounded, size: 40, box: 60, onTap: p.previous),
              PlayButton(playing: p.playing, onTap: p.playPause, size: 72),
              IconBtn(Icons.skip_next_rounded, size: 40, box: 60, onTap: p.hasNext ? p.next : null),
              RepeatButton(mode: p.repeat, onTap: p.cycleRepeat, size: 24),
            ],
          ),
          if (showSpec) ...[const SizedBox(height: 14), Visualizer(spec: spec, color: c.accent, height: 36)],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconBtn(
                Icons.tune_rounded,
                size: 22,
                box: 48,
                active: app.settings.eqEnabled,
                onTap: () => showAudioPanel(context),
              ),
              const VideoToggle(size: 22, box: 48),
              IconBtn(
                Icons.lyrics_outlined,
                size: 22,
                box: 48,
                onTap: () => _sheet(context, (_) => const _CurrentLyrics()),
              ),
              IconBtn(
                Icons.queue_music_rounded,
                size: 22,
                box: 48,
                onTap: () => _sheet(context, (_) => const QueuePanel(width: null, transparent: true)),
              ),
              Builder(
                builder: (ctx) => IconBtn(
                  Icons.bedtime_outlined,
                  size: 22,
                  box: 48,
                  active: p.sleepAt != null || p.sleepAfterTrack,
                  onTap: () {
                    final box = ctx.findRenderObject() as RenderBox;
                    showSleepMenu(ctx, box.localToGlobal(box.size.topLeft(Offset.zero)));
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ];
        return GestureDetector(
          // Змахування вниз закриває плеєр.
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 400) Navigator.of(context).pop();
          },
          child: Scaffold(
            backgroundColor: c.bg,
            body: Stack(
              fit: StackFit.expand,
              children: [
                BlurredCover(s.coverFile),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [c.bg.withValues(alpha: 0.3), c.bg.withValues(alpha: 0.9)],
                    ),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: wide
                        // Телефон горизонтально: обкладинка чи відео ліворуч, керування праворуч.
                        ? Column(
                            children: [
                              topBar,
                              Expanded(
                                child: Row(
                                  children: [
                                    Expanded(child: Center(child: stage)),
                                    const SizedBox(width: 24),
                                    Expanded(
                                      child: Center(
                                        child: SingleChildScrollView(child: Column(children: controls)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : low
                        ? SingleChildScrollView(
                            child: Column(
                              children: [
                                topBar,
                                const SizedBox(height: 8),
                                stage,
                                const SizedBox(height: 8),
                                ...controls,
                              ],
                            ),
                          )
                        : Column(children: [topBar, const Spacer(), stage, const Spacer(), ...controls]),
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

/// Текст того, що грає зараз: зміна треку не лишає на екрані старий текст.
class _CurrentLyrics extends StatelessWidget {
  const _CurrentLyrics();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.player, app.library]),
    builder: (context, _) {
      final s = app.player.current;
      return s == null ? const SizedBox.shrink() : LyricsView(key: ValueKey(s.id), song: s);
    },
  );
}
