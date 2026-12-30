import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../audio/player_engine.dart';
import '../../core/format.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import '../pages/artist_page.dart';
import 'common.dart';
import '../audio_panel.dart';
import 'track_actions.dart';
import 'wave_seekbar.dart';

/// Нижня панель: трек, керування, прогрес, гучність.
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(top: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ListenableBuilder(
        listenable: Listenable.merge([app.player, app.library, app.nav, app.settings]),
        builder: (context, _) => Row(
          children: [
            // Без const: віджети мають перебудовуватися разом з ListenableBuilder.
            Expanded(flex: 3, child: _NowPlayingInfo()),
            Expanded(flex: 4, child: _Controls()),
            Expanded(flex: 3, child: _RightControls()),
          ],
        ),
      ),
    );
  }
}

class _NowPlayingInfo extends StatelessWidget {
  const _NowPlayingInfo();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = app.player.current;
    if (s == null) {
      return Row(
        children: [
          Cover(null, size: 56, radius: 8, seed: 0),
          const SizedBox(width: 14),
          Text('Нічого не грає', style: TextStyle(color: c.text3, fontSize: 13)),
        ],
      );
    }
    return Row(
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => app.nav.setNowPlaying(!app.nav.nowPlayingOpen),
            child: OwnNode(
              child: Tooltip(
                message: 'Відкрити плеєр на весь екран',
                child: Hero(
                  tag: 'np-cover',
                  child: Cover(s.coverFile, size: 56, radius: 8, seed: s.album.isEmpty ? s.id : s.album),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Flexible(
          child: GestureDetector(
            onSecondaryTapDown: (d) => showTrackMenu(context, d.globalPosition, [s]),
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
                const SizedBox(height: 3),
                MouseRegion(
                  cursor: s.artist.isEmpty ? MouseCursor.defer : SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: s.artist.isEmpty
                        ? null
                        : () => openArtist(context, s.artist, const Offset(90, 700)),
                    child: Text(
                      displayArtist(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: c.text2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconBtn(
          s.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          size: 18,
          color: s.liked ? c.accent : null,
          tooltip: s.liked ? 'Прибрати з улюблених' : 'В улюблені',
          onTap: () => app.library.setLiked(s.id, !s.liked),
        ),
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls();

  @override
  Widget build(BuildContext context) {
    final p = app.player;
    final has = p.current != null;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconBtn(
              Icons.shuffle_rounded,
              size: 18,
              active: p.shuffle,
              tooltip: 'Перемішування',
              onTap: p.toggleShuffle,
            ),
            const SizedBox(width: 8),
            IconBtn(
              Icons.skip_previous_rounded,
              size: 24,
              tooltip: 'Попередній',
              onTap: has ? p.previous : null,
            ),
            const SizedBox(width: 8),
            PlayButton(playing: p.playing, onTap: p.playPause, size: 38),
            const SizedBox(width: 8),
            IconBtn(
              Icons.skip_next_rounded,
              size: 24,
              tooltip: 'Наступний',
              onTap: has && p.hasNext ? p.next : null,
            ),
            const SizedBox(width: 8),
            RepeatButton(mode: p.repeat, onTap: p.cycleRepeat),
          ],
        ),
        const SizedBox(height: 4),
        const SeekBar(),
      ],
    );
  }
}

class RepeatButton extends StatelessWidget {
  const RepeatButton({super.key, required this.mode, required this.onTap, this.size = 18});
  final LoopMode mode;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => IconBtn(
    mode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
    size: size,
    active: mode != LoopMode.off,
    tooltip: switch (mode) {
      LoopMode.off => 'Повтор вимкнено',
      LoopMode.all => 'Повтор усіх',
      LoopMode.one => 'Повтор одного',
    },
    onTap: onTap,
  );
}

class PlayButton extends StatefulWidget {
  const PlayButton({super.key, required this.playing, required this.onTap, this.size = 38});
  final bool playing;
  final VoidCallback onTap;
  final double size;

  @override
  State<PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends State<PlayButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hover ? 1.06 : 1,
          duration: const Duration(milliseconds: 120),
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(color: c.text, shape: BoxShape.circle),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: Icon(
                widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(widget.playing),
                size: widget.size * 0.58,
                color: c.bg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Смуга прогресу: потовщується при наведенні, показує час.
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.showTimes = true, this.waveHeight = 26});
  final bool showTimes;

  /// Висота хвильової форми (якщо трек проаналізовано).
  final double waveHeight;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final p = app.player;
    // Перебудовуємось, коли аналізатор підготував хвилю для треку.
    return ValueListenableBuilder<int?>(
      valueListenable: app.analyzer.analyzed,
      builder: (context, _, _) => ValueListenableBuilder<Duration>(
        valueListenable: p.positionNotifier,
        builder: (context, pos, _) {
          final total = p.duration.inMilliseconds > 0
              ? p.duration.inMilliseconds
              : (p.current?.durationMs ?? 0);
          final value = _drag ?? (total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0);
          final shownPos = _drag != null ? Duration(milliseconds: (_drag! * total).round()) : pos;
          final timeStyle = TextStyle(
            fontSize: 11,
            color: c.text3,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
          final s = p.current;
          final wave = s != null && app.settings.waveformSeekbar ? app.analyzer.wave(s) : null;
          if (wave != null) {
            return Row(
              children: [
                if (widget.showTimes)
                  SizedBox(
                    width: 44,
                    child: Text(formatDuration(pos), textAlign: TextAlign.right, style: timeStyle),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: WaveSeekBar(wave: wave, height: widget.waveHeight),
                ),
                const SizedBox(width: 10),
                if (widget.showTimes) SizedBox(width: 44, child: Text(formatMs(total), style: timeStyle)),
              ],
            );
          }
          return Row(
            children: [
              if (widget.showTimes)
                SizedBox(
                  width: 44,
                  child: Text(formatDuration(shownPos), textAlign: TextAlign.right, style: timeStyle),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: MouseRegion(
                  onEnter: (_) => setState(() => _hover = true),
                  onExit: (_) => setState(() => _hover = false),
                  child: SizedBox(
                    height: 16,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: _hover || _drag != null ? 5 : 3,
                        activeTrackColor: _hover || _drag != null ? c.accent : c.text,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: _hover || _drag != null ? 6 : 0,
                          elevation: 0,
                        ),
                      ),
                      child: OwnNode(
                        child: Slider(
                          value: value,
                          onChanged: total > 0 ? (v) => setState(() => _drag = v) : null,
                          onChangeEnd: (v) {
                            p.seek(Duration(milliseconds: (v * total).round()));
                            setState(() => _drag = null);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (widget.showTimes) SizedBox(width: 44, child: Text(formatMs(total), style: timeStyle)),
            ],
          );
        },
      ),
    );
  }
}

class _RightControls extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = app.player;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconBtn(
          Icons.lyrics_outlined,
          size: 18,
          tooltip: 'Текст пісні',
          active: app.nav.nowPlayingOpen && app.nav.npTab == NowPlayingTab.lyrics,
          onTap: () => app.nav.setNowPlaying(
            !(app.nav.nowPlayingOpen && app.nav.npTab == NowPlayingTab.lyrics),
            tab: NowPlayingTab.lyrics,
          ),
        ),
        IconBtn(
          Icons.tune_rounded,
          size: 18,
          tooltip: 'Звук: еквалайзер, швидкість…',
          active: app.settings.eqEnabled,
          onTap: () => showAudioPanel(context),
        ),
        Builder(
          builder: (ctx) => IconBtn(
            Icons.bedtime_outlined,
            size: 18,
            active: p.sleepAt != null || p.sleepAfterTrack,
            tooltip: p.sleepAt != null
                ? 'Таймер сну: ${formatDuration(p.sleepAt!.difference(DateTime.now()))}'
                : (p.sleepAfterTrack ? 'Зупинка після цього треку' : 'Таймер сну'),
            onTap: () {
              final box = ctx.findRenderObject() as RenderBox;
              showSleepMenu(ctx, box.localToGlobal(box.size.topLeft(Offset.zero)));
            },
          ),
        ),
        IconBtn(
          Icons.queue_music_rounded,
          size: 19,
          active: app.nav.queueOpen,
          tooltip: 'Черга (Ctrl+Q)',
          onTap: app.nav.toggleQueue,
        ),
        const SizedBox(width: 4),
        IconBtn(
          p.muted || p.volume == 0
              ? Icons.volume_off_rounded
              : p.volume < 0.5
              ? Icons.volume_down_rounded
              : Icons.volume_up_rounded,
          size: 19,
          tooltip: 'Без звуку',
          onTap: p.toggleMute,
        ),
        SizedBox(
          width: 110,
          child: Listener(
            onPointerSignal: (e) {
              // Колесо миші над повзунком змінює гучність.
              if (e is PointerScrollEvent) {
                p.setVolume(p.volume - e.scrollDelta.dy.sign * 0.05);
              }
            },
            child: OwnNode(
              child: Slider(value: p.muted ? 0 : p.volume, onChanged: p.setVolume),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconBtn(
          Icons.picture_in_picture_alt_rounded,
          size: 17,
          tooltip: 'Міні-плеєр (Ctrl+M)',
          onTap: () => app.system.setMiniMode(true),
        ),
        IconBtn(
          app.nav.nowPlayingOpen ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
          size: 17,
          tooltip: 'На весь екран',
          onTap: () => app.nav.setNowPlaying(!app.nav.nowPlayingOpen),
        ),
      ],
    );
  }
}
