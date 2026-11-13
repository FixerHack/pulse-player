import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../party/party_engine.dart';
import '../../party/party_set.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/party_widgets.dart';
import 'party_page.dart';

/// Live-екран сету: великий таймер, керування діджея й Soundboard.
///
/// Клавіші: Enter — «Далі», Пробіл — пауза сету, F1–F12 і 1–9 — пади.
class PartyLivePage extends StatefulWidget {
  const PartyLivePage({super.key});

  @override
  State<PartyLivePage> createState() => _PartyLivePageState();
}

class _PartyLivePageState extends State<PartyLivePage> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static final _fKeys = [
    LogicalKeyboardKey.f1, LogicalKeyboardKey.f2, LogicalKeyboardKey.f3, LogicalKeyboardKey.f4, //
    LogicalKeyboardKey.f5, LogicalKeyboardKey.f6, LogicalKeyboardKey.f7, LogicalKeyboardKey.f8,
    LogicalKeyboardKey.f9, LogicalKeyboardKey.f10, LogicalKeyboardKey.f11, LogicalKeyboardKey.f12,
  ];
  static final _digits = [
    LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, //
    LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
  ];

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    // Не перехоплюємо введення в текстові поля.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) return KeyEventResult.ignored;
    final k = e.logicalKey;
    var pad = _fKeys.indexOf(k);
    if (pad < 0) pad = _digits.indexOf(k);
    if (pad >= 0) {
      final pads = app.party.pads;
      if (pad < pads.length && pads[pad].isNotEmpty) app.partyEngine.playSound(pads[pad]);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      app.partyEngine.next();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.space) {
      app.partyEngine.togglePause();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: app.partyEngine,
        builder: (context, _) {
          final eng = app.partyEngine;
          final set = eng.set;
          if (set == null || eng.phase == PartyPhase.idle) {
            return EmptyState(
              icon: Icons.sensors_off_rounded,
              title: 'Сет не запущено',
              text: 'Відкрийте сет у Party Mode і натисніть «Запустити».',
              action: PillButton(label: 'Party Mode', primary: true, onTap: () => app.nav.go(const PartyRoute())),
            );
          }
          final wide = MediaQuery.sizeOf(context).width > 1000;
          final main = ListView(
            padding: EdgeInsets.fromLTRB(hpad(context), 20, hpad(context), 32),
            children: [
              Row(
                children: [
                  IconBtn(Icons.arrow_back_rounded, tooltip: 'До сету', onTap: () => app.nav.go(PartySetRoute(set.id))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      set.name,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.text),
                    ),
                  ),
                  _LiveBadge(paused: eng.paused, finished: eng.phase == PartyPhase.finished),
                ],
              ),
              const SizedBox(height: 18),
              if (eng.phase == PartyPhase.finished) _Finished(set: set) else _NowBlock(),
              const SizedBox(height: 18),
              if (eng.running) _Controls(),
              const SizedBox(height: 18),
              _Volumes(),
              const SizedBox(height: 20),
              Text('SOUNDBOARD', style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: c.text3)),
              const SizedBox(height: 10),
              const SoundPads(compact: true),
              const SizedBox(height: 10),
              if (isDesktop)
                Text(
                  'Enter — «Далі» · Пробіл — пауза сету · F1–F12 / 1–9 — пади',
                  style: TextStyle(fontSize: 12, color: c.text3),
                ),
              if (!wide) ...[const SizedBox(height: 20), _Timeline(set: set)],
            ],
          );
          if (!wide) return main;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: main),
              Container(
                width: 340,
                decoration: BoxDecoration(border: Border(left: BorderSide(color: c.border))),
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 24, 16, 24), children: [_Timeline(set: set)]),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge({required this.paused, required this.finished});
  final bool paused, finished;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (text, color) = finished
        ? ('ЗАВЕРШЕНО', c.text3)
        : paused
        ? ('ПАУЗА', const Color(0xFFFFC65C))
        : ('LIVE', const Color(0xFFFF4D6A));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1)),
        ],
      ),
    );
  }
}

class _NowBlock extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables — має перебудовуватись разом з live-екраном.
  _NowBlock();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final eng = app.partyEngine;
    final b = eng.block;
    final next = eng.nextBlock;
    if (b == null) return const SizedBox(height: 200);
    final (icon, label, color) = blockLook(b.kind);
    final song = eng.currentSong ?? app.party.song(b.songHash);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.22), c.surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                'БЛОК ${eng.index + 1} / ${eng.set!.blocks.length} · ${label.toUpperCase()}',
                style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.6),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              if (song != null && (b.kind == BlockKind.track || b.kind == BlockKind.hold)) ...[
                Cover(song.coverFile, size: 84, radius: 12, seed: song.id),
                const SizedBox(width: 18),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song != null && b.kind == BlockKind.track ? song.title : blockTitle(b),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c.text, height: 1.2),
                    ),
                    if (song != null && b.kind == BlockKind.track && song.artist.isNotEmpty)
                      Text(song.artist, style: TextStyle(fontSize: 14, color: c.text2)),
                    if (eng.waitingLabel != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(eng.waitingLabel!, style: const TextStyle(color: Color(0xFFFFB547), fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          ValueListenableBuilder<int>(
            valueListenable: eng.positionNotifier,
            builder: (context, _, _) {
              final rem = eng.remainingMs;
              final len = eng.blockLengthMs;
              final el = eng.elapsedMs;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        rem == null ? '∞' : '−${formatMs(rem)}',
                        style: TextStyle(
                          fontSize: 64,
                          height: 1,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -2,
                          color: rem != null && rem < 10000 ? const Color(0xFFFF6B7A) : c.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(formatMs(el), style: TextStyle(fontSize: 16, color: c.text3)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: len == null ? null : (el / len).clamp(0.0, 1.0),
                      minHeight: 6,
                      color: color,
                      backgroundColor: c.surface2,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          Text(
            next == null ? 'Далі: кінець сету' : 'Далі: ${blockLook(next.kind).$2} — ${blockTitle(next)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.text2, fontSize: 14),
          ),
        ],
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _Controls();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final eng = app.partyEngine;
    final hold = eng.block?.kind == BlockKind.hold;
    Widget big(String label, IconData icon, Color bg, Color fg, VoidCallback onTap, {double flex = 1}) => Expanded(
      flex: (flex * 10).round(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: SizedBox(
              height: 64,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: fg, size: 24),
                  const SizedBox(height: 3),
                  Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        big(hold ? 'Далі (відпустити)' : 'Далі', Icons.skip_next_rounded, c.accent, c.onAccent, eng.next, flex: 1.6),
        big(
          eng.paused ? 'Продовжити' : 'Пауза сету',
          eng.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
          c.surface2,
          c.text,
          eng.togglePause,
        ),
        big('Пропустити', Icons.fast_forward_rounded, c.surface2, c.text, eng.skip),
        big('Стоп', Icons.stop_rounded, const Color(0xFF5A1E28), const Color(0xFFFF8A96), () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Аварійна зупинка?'),
              content: const Text('Музика й ефекти плавно стихнуть за 2 секунди, сет зупиниться.'),
              actions: [
                PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx, false)),
                PillButton(label: 'Зупинити', primary: true, onTap: () => Navigator.pop(ctx, true)),
              ],
            ),
          );
          if (ok == true) await eng.emergencyStop();
        }),
      ],
    );
  }
}

class _Volumes extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _Volumes();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final eng = app.partyEngine;
    Widget row(String label, IconData icon, double v, ValueChanged<double> on) => Row(
      children: [
        Icon(icon, size: 18, color: c.text3),
        const SizedBox(width: 8),
        SizedBox(width: 70, child: Text(label, style: TextStyle(color: c.text2, fontSize: 13))),
        Expanded(child: Slider(value: v, onChanged: on)),
        SizedBox(width: 40, child: Text('${(v * 100).round()}%', style: TextStyle(color: c.text3, fontSize: 12))),
      ],
    );
    return Column(
      children: [
        row('Музика', Icons.music_note_rounded, eng.musicVolume, eng.setMusicVolume),
        row('Ефекти', Icons.campaign_rounded, eng.fxVolume, eng.setFxVolume),
      ],
    );
  }
}

class _Finished extends StatelessWidget {
  const _Finished({required this.set});
  final PartySet set;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.border)),
      child: Column(
        children: [
          Icon(Icons.celebration_rounded, size: 48, color: c.accent),
          const SizedBox(height: 10),
          Text('Сет завершено', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c.text)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              PillButton(label: 'Ще раз', icon: Icons.replay_rounded, primary: true, onTap: () => app.partyEngine.start(set)),
              PillButton(label: 'До редактора', onTap: () => app.nav.go(PartySetRoute(set.id))),
            ],
          ),
        ],
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.set});
  final PartySet set;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final eng = app.partyEngine;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('ТАЙМЛАЙН', style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: c.text3)),
        const SizedBox(height: 10),
        for (var i = 0; i < set.blocks.length; i++)
          Builder(
            builder: (context) {
              final b = set.blocks[i];
              final (icon, _, color) = blockLook(b.kind);
              final cur = i == eng.index;
              final done = i < eng.index;
              return HoverBox(
                selected: cur,
                onTap: eng.running ? () => eng.jumpTo(i) : null,
                builder: (_, _) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text('${i + 1}', style: TextStyle(color: c.text3, fontSize: 11)),
                      ),
                      Icon(icon, size: 16, color: done ? c.text3 : color),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          blockTitle(b),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: done ? c.text3 : c.text,
                            fontWeight: cur ? FontWeight.w700 : FontWeight.w400,
                            decoration: done ? TextDecoration.lineThrough : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        if (eng.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Натисніть блок, щоб перейти до нього.', style: TextStyle(fontSize: 11.5, color: c.text3)),
          ),
      ],
    );
  }
}
