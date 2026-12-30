import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../party/party_set.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/party_widgets.dart';
import '../widgets/track_list.dart';

/// Редактор сету: блоки з drag & drop, кожен розгортається для налаштувань.
class PartyEditorPage extends StatefulWidget {
  const PartyEditorPage({super.key, required this.id});
  final String id;

  @override
  State<PartyEditorPage> createState() => _PartyEditorPageState();
}

class _PartyEditorPageState extends State<PartyEditorPage> {
  String? _open;
  Timer? _saveTimer;

  PartySet? get _set => app.party.byId(widget.id);

  void _changed() {
    setState(() {});
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      final s = _set;
      if (s != null) app.party.save(s);
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    final s = _set;
    if (s != null && _saveTimer != null) app.party.save(s);
    super.dispose();
  }

  Future<void> _add(BlockKind kind, {int? at}) async {
    final s = _set!;
    final pos = at ?? s.blocks.length;
    List<SetBlock> blocks;
    switch (kind) {
      case BlockKind.track:
        final songs = await pickSongs(context);
        if (songs == null || songs.isEmpty) return;
        blocks = [];
        for (var i = 0; i < songs.length; i++) {
          if (i > 0) blocks.add(SetBlock.transition());
          blocks.add(SetBlock.track(songs[i].fileHash));
        }
      case BlockKind.effect:
        final snd = await pickSound(context);
        if (snd == null) return;
        blocks = [SetBlock.effect(snd.id)];
      case BlockKind.announce:
        final snd = await _pickAnnouncement();
        if (snd == null) return;
        blocks = [SetBlock.announce(snd)];
      case BlockKind.pause:
        blocks = [SetBlock.pause()];
      case BlockKind.hold:
        blocks = [SetBlock.hold()];
      case BlockKind.transition:
        blocks = [SetBlock.transition()];
    }
    s.blocks.insertAll(pos, blocks);
    _open = blocks.length == 1 ? blocks.first.id : null;
    _changed();
  }

  /// Оголошення — свій запис (файл) або будь-який наявний звук.
  Future<String?> _pickAnnouncement() async {
    final custom = app.party.sounds.where((s) => !s.builtIn).toList();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Оголошення'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, '+file'),
            child: const Row(children: [Icon(Icons.upload_file_rounded, size: 18), SizedBox(width: 12), Text('Вибрати аудіофайл…')]),
          ),
          for (final s in custom)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s.id),
              child: Row(children: [const Icon(Icons.mic_rounded, size: 18), const SizedBox(width: 12), Text(s.name)]),
            ),
        ],
      ),
    );
    if (v != '+file') return v;
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Аудіо', extensions: ['mp3', 'wav', 'ogg', 'opus', 'm4a', 'flac', 'aac']),
      ],
    );
    if (f == null) return null;
    return (await app.party.addSound(f.path)).id;
  }

  Future<void> _addMenu(BuildContext context, {int? at}) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final pos = box == null ? Offset.zero : box.localToGlobal(Offset(0, box.size.height));
    final v = await showMenu<BlockKind>(
      context: context,
      position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        for (final k in BlockKind.values)
          PopupMenuItem(
            value: k,
            height: 40,
            child: Row(
              children: [
                Icon(blockLook(k).$1, size: 18, color: blockLook(k).$3),
                const SizedBox(width: 12),
                Text(blockLook(k).$2),
              ],
            ),
          ),
      ],
    );
    if (v != null) await _add(v, at: at);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: Listenable.merge([app.party, app.partyEngine]),
      builder: (context, _) {
        final s = _set;
        if (s == null) {
          return EmptyState(
            icon: Icons.view_timeline_rounded,
            title: 'Сет не знайдено',
            action: PillButton(label: 'До Party Mode', onTap: () => app.nav.go(const PartyRoute())),
          );
        }
        final eng = app.partyEngine;
        final live = eng.running && eng.set?.id == s.id;
        return DragTarget<DraggedTracks>(
          onAcceptWithDetails: (d) {
            for (final id in d.data.ids) {
              final song = app.library.byId[id];
              if (song == null) continue;
              if (s.blocks.isNotEmpty && s.blocks.last.kind == BlockKind.track) s.blocks.add(SetBlock.transition());
              s.blocks.add(SetBlock.track(song.fileHash));
            }
            _changed();
          },
          builder: (context, cand, _) => ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 40),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 24, bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconBtn(Icons.arrow_back_rounded, tooltip: 'Party Mode', onTap: () => app.nav.go(const PartyRoute())),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              onTap: () async {
                                final n = await promptText(context, title: 'Назва сету', initial: s.name);
                                if (n != null) {
                                  s.name = n;
                                  _changed();
                                }
                              },
                              child: Text(
                                s.name,
                                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: c.text),
                              ),
                            ),
                            Text(
                              '${s.blocks.length} ${plural(s.blocks.length, 'блок', 'блоки', 'блоків')} · '
                              'загалом ≈ ${formatLongDuration(Duration(milliseconds: app.party.totalMs(s)))}'
                              '${s.blocks.any((b) => b.kind == BlockKind.hold) ? ' + утримання' : ''}',
                              style: TextStyle(fontSize: 13, color: c.text2),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    PillButton(
                      label: live ? 'Live-екран' : 'Запустити сет',
                      icon: live ? Icons.sensors_rounded : Icons.play_arrow_rounded,
                      primary: true,
                      onTap: s.blocks.isEmpty
                          ? null
                          : () async {
                              if (!live) await eng.start(s);
                              app.nav.go(const PartyLiveRoute());
                            },
                    ),
                    Builder(
                      builder: (ctx) => PillButton(label: 'Додати блок', icon: Icons.add_rounded, onTap: () => _addMenu(ctx)),
                    ),
                    PillButton(label: 'Треки', icon: Icons.music_note_rounded, onTap: () => _add(BlockKind.track)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Перетягуйте блоки за ⋮⋮, щоб змінити порядок. Треки можна перетягнути сюди з бібліотеки.',
                  style: TextStyle(fontSize: 12, color: c.text3),
                ),
                const SizedBox(height: 12),
                if (cand.isNotEmpty)
                  Container(
                    height: 48,
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      border: Border.all(color: c.accent),
                      color: c.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text('+ Додати в кінець сету', style: TextStyle(color: c.accent, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            itemCount: s.blocks.length,
            onReorderItem: (from, to) {
              final b = s.blocks.removeAt(from);
              s.blocks.insert(to, b);
              _changed();
            },
            itemBuilder: (context, i) {
              final b = s.blocks[i];
              return _BlockCard(
                key: ValueKey(b.id),
                index: i,
                block: b,
                open: _open == b.id,
                current: live && eng.index == i,
                onToggle: () => setState(() => _open = _open == b.id ? null : b.id),
                onChanged: _changed,
                onDelete: () {
                  s.blocks.removeAt(i);
                  _changed();
                },
                onDuplicate: () {
                  s.blocks.insert(i + 1, b.copy());
                  _changed();
                },
                onPlayFrom: () async {
                  await eng.start(s, from: i);
                  app.nav.go(const PartyLiveRoute());
                },
              );
            },
          ),
        );
      },
    );
  }
}

class _BlockCard extends StatelessWidget {
  const _BlockCard({
    super.key,
    required this.index,
    required this.block,
    required this.open,
    required this.current,
    required this.onToggle,
    required this.onChanged,
    required this.onDelete,
    required this.onDuplicate,
    required this.onPlayFrom,
  });
  final int index;
  final SetBlock block;
  final bool open;
  final bool current;
  final VoidCallback onToggle;
  final VoidCallback onChanged;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final VoidCallback onPlayFrom;

  String _subtitle() {
    final b = block;
    final song = app.party.song(b.songHash);
    switch (b.kind) {
      case BlockKind.track:
        final parts = <String>[
          if (song != null) song.artist,
          if (song != null) formatMs(trackSpanMs(b, song)),
          if (b.cueInMs > 0 || b.cueOutMs != null) 'cue ${formatMs(b.cueInMs)}–${formatMs(b.cueOutMs ?? song?.durationMs ?? 0)}',
          if (b.fadeInMs > 0) 'fade in ${(b.fadeInMs / 1000).toStringAsFixed(1)} с',
          if (b.fadeOutMs > 0) 'fade out ${(b.fadeOutMs / 1000).toStringAsFixed(1)} с',
          if (b.cues.isNotEmpty) '${b.cues.length} ${plural(b.cues.length, 'ефект', 'ефекти', 'ефектів')}',
        ];
        return parts.where((x) => x.isNotEmpty).join(' · ');
      case BlockKind.hold:
        return song == null ? 'Тиша, поки ви не натиснете «Далі»' : 'Відрізок зациклюється, поки ви не натиснете «Далі»';
      case BlockKind.effect || BlockKind.announce:
        return b.wait ? 'Сет чекає, поки звук закінчиться' : 'Звучить поверх наступного блоку';
      case BlockKind.pause:
        return 'Тиша';
      case BlockKind.transition:
        return 'Між сусідніми треками';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (icon, label, color) = blockLook(block.kind);
    final missing = (block.kind == BlockKind.track && app.party.song(block.songHash) == null);
    final compactTransition = block.kind == BlockKind.transition && !open;
    return Padding(
      padding: EdgeInsets.only(bottom: compactTransition ? 4 : 8),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: current ? c.accent : (open ? color.withValues(alpha: 0.6) : c.border), width: current ? 2 : 1),
        ),
        child: Column(
          children: [
            HoverBox(
              onTap: onToggle,
              radius: 12,
              builder: (_, hover) => Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: compactTransition ? 2 : 8),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: index,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.drag_indicator_rounded, size: 18, color: c.text3),
                        ),
                      ),
                    ),
                    Container(
                      width: compactTransition ? 26 : 34,
                      height: compactTransition ? 26 : 34,
                      decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(9)),
                      child: Icon(icon, size: compactTransition ? 15 : 18, color: color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${index + 1}. ${blockTitle(block)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: missing ? c.danger : c.text,
                              fontSize: compactTransition ? 12.5 : 14,
                              fontWeight: compactTransition ? FontWeight.w500 : FontWeight.w600,
                            ),
                          ),
                          if (!compactTransition)
                            Text(
                              '$label · ${_subtitle()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.text3, fontSize: 12),
                            ),
                        ],
                      ),
                    ),
                    if (hover || open) ...[
                      IconBtn(Icons.play_circle_outline_rounded, size: 18, box: 30, tooltip: 'Запустити сет з цього блоку', onTap: onPlayFrom),
                      IconBtn(Icons.copy_rounded, size: 17, box: 30, tooltip: 'Дублювати', onTap: onDuplicate),
                      IconBtn(Icons.delete_outline_rounded, size: 18, box: 30, tooltip: 'Видалити', onTap: onDelete),
                    ],
                    Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: c.text3, size: 20),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: _BlockSettings(block: block, onChanged: onChanged),
              ),
          ],
        ),
      ),
    );
  }
}

// ======================= Налаштування блоків =======================

class _BlockSettings extends StatelessWidget {
  const _BlockSettings({required this.block, required this.onChanged});
  final SetBlock block;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final b = block;
    final song = app.party.song(b.songHash);
    switch (b.kind) {
      case BlockKind.track || BlockKind.hold:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PillButton(
                  label: song == null ? 'Вибрати трек' : 'Інший трек',
                  icon: Icons.library_music_rounded,
                  onTap: () async {
                    final s = await pickSongs(context, multi: false, title: 'Трек для блоку');
                    if (s == null || s.isEmpty) return;
                    b
                      ..songHash = s.first.fileHash
                      ..cueInMs = 0
                      ..cueOutMs = null
                      ..cues.clear();
                    onChanged();
                  },
                ),
                if (b.kind == BlockKind.hold && song != null)
                  PillButton(
                    label: 'Без треку (тиша)',
                    onTap: () {
                      b.songHash = null;
                      onChanged();
                    },
                  ),
                if (song != null)
                  PillButton(
                    label: 'Прослухати з cue',
                    icon: Icons.headphones_rounded,
                    onTap: () async {
                      await app.player.playSongs([song.id]);
                      await Future<void>.delayed(const Duration(milliseconds: 400));
                      await app.player.seek(Duration(milliseconds: b.cueInMs));
                    },
                  ),
              ],
            ),
            if (song != null) ...[
              const SizedBox(height: 14),
              _CueEditor(block: b, song: song, onChanged: onChanged),
              const SizedBox(height: 6),
              _Slider(
                label: 'Гучність',
                value: b.gainDb,
                min: -12,
                max: 6,
                format: (v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
                onChanged: (v) {
                  b.gainDb = (v * 2).round() / 2;
                  onChanged();
                },
              ),
              _Slider(
                label: 'Fade in',
                value: b.fadeInMs / 1000,
                min: 0,
                max: 15,
                format: (v) => v == 0 ? 'немає' : '${v.toStringAsFixed(1)} с',
                onChanged: (v) {
                  b.fadeInMs = (v * 2).round() * 500;
                  onChanged();
                },
              ),
              if (b.kind == BlockKind.track) ...[
                _Slider(
                  label: 'Fade out',
                  value: b.fadeOutMs / 1000,
                  min: 0,
                  max: 15,
                  format: (v) => v == 0 ? 'немає' : '${v.toStringAsFixed(1)} с',
                  onChanged: (v) {
                    b.fadeOutMs = (v * 2).round() * 500;
                    onChanged();
                  },
                ),
                _CueEffects(block: b, song: song, onChanged: onChanged),
              ],
            ] else if (b.kind == BlockKind.hold)
              const _Hint('Без треку сет просто чекає в тиші, поки ви не натиснете «Далі» (наприклад, під час тосту).'),
          ],
        );
      case BlockKind.pause:
        return _TimeField(
          label: 'Тривалість паузи',
          ms: b.durationMs,
          onChanged: (ms) {
            b.durationMs = max(500, ms);
            onChanged();
          },
        );
      case BlockKind.effect || BlockKind.announce:
        final snd = app.party.sound(b.soundId);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PillButton(
                  label: snd?.name ?? 'Вибрати звук',
                  icon: Icons.graphic_eq_rounded,
                  onTap: () async {
                    final s = await pickSound(context);
                    if (s != null) {
                      b.soundId = s.id;
                      onChanged();
                    }
                  },
                ),
                if (snd != null)
                  PillButton(label: 'Прослухати', icon: Icons.play_arrow_rounded, onTap: () => app.partyEngine.playSound(snd.id, gainDb: b.gainDb)),
              ],
            ),
            const SizedBox(height: 6),
            _Switch(
              'Чекати кінця звуку',
              'Інакше звук іде поверх наступного блоку',
              b.wait,
              (v) {
                b.wait = v;
                onChanged();
              },
            ),
            if (b.kind == BlockKind.announce)
              _Switch(
                'Приглушувати музику',
                'Музика тихіше, поки звучить оголошення',
                b.duckMusic,
                (v) {
                  b.duckMusic = v;
                  onChanged();
                },
              ),
            _Slider(
              label: 'Гучність',
              value: b.gainDb,
              min: -12,
              max: 6,
              format: (v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
              onChanged: (v) {
                b.gainDb = (v * 2).round() / 2;
                onChanged();
              },
            ),
          ],
        );
      case BlockKind.transition:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<TransitionKind>(
              segments: const [
                ButtonSegment(value: TransitionKind.crossfade, label: Text('Crossfade')),
                ButtonSegment(value: TransitionKind.cut, label: Text('Різкий')),
                ButtonSegment(value: TransitionKind.fadeOutPause, label: Text('Fade out → пауза')),
              ],
              selected: {b.transition},
              onSelectionChanged: (v) {
                b.transition = v.first;
                onChanged();
              },
            ),
            const SizedBox(height: 8),
            if (b.transition != TransitionKind.cut)
              _Slider(
                label: b.transition == TransitionKind.crossfade ? 'Crossfade' : 'Fade out',
                value: b.durationMs / 1000,
                min: 0.5,
                max: 20,
                format: (v) => '${v.toStringAsFixed(1)} с',
                onChanged: (v) {
                  b.durationMs = (v * 2).round() * 500;
                  onChanged();
                },
              ),
            if (b.transition == TransitionKind.fadeOutPause)
              _Slider(
                label: 'Пауза',
                value: b.pauseMs / 1000,
                min: 0,
                max: 30,
                format: (v) => '${v.toStringAsFixed(1)} с',
                onChanged: (v) {
                  b.pauseMs = (v * 2).round() * 500;
                  onChanged();
                },
              ),
            const _Hint('Перехід діє між треком перед ним і наступним блоком.'),
          ],
        );
    }
  }
}

/// Хвиля треку з ручками cue in / cue out і мітками ефектів.
class _CueEditor extends StatefulWidget {
  const _CueEditor({required this.block, required this.song, required this.onChanged});
  final SetBlock block;
  final Song song;
  final VoidCallback onChanged;

  @override
  State<_CueEditor> createState() => _CueEditorState();
}

class _CueEditorState extends State<_CueEditor> {
  bool _dragOut = false;

  int get _total => max(1, widget.song.durationMs);

  void _drag(Offset local, double width, {bool start = false}) {
    final b = widget.block;
    final ms = ((local.dx / width).clamp(0.0, 1.0) * _total).round();
    if (start) {
      final outMs = b.cueOutMs ?? _total;
      _dragOut = (ms - outMs).abs() < (ms - b.cueInMs).abs();
    }
    if (_dragOut) {
      b.cueOutMs = ms >= _total - 250 ? null : max(ms, b.cueInMs + 1000);
    } else {
      b.cueInMs = min(ms, (b.cueOutMs ?? _total) - 1000).clamp(0, _total);
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final b = widget.block;
    final wave = app.analyzer.wave(widget.song);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            onHorizontalDragStart: (d) => _drag(d.localPosition, box.maxWidth, start: true),
            onHorizontalDragUpdate: (d) => _drag(d.localPosition, box.maxWidth),
            onTapDown: (d) => _drag(d.localPosition, box.maxWidth, start: true),
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: SizedBox(
                height: 74,
                width: double.infinity,
                child: CustomPaint(
                  painter: _CuePainter(
                    wave: wave,
                    inFrac: b.cueInMs / _total,
                    outFrac: (b.cueOutMs ?? _total) / _total,
                    cues: [for (final q in b.cues) q.atMs / _total],
                    accent: c.accent,
                    dim: c.text3,
                    bg: c.surface2,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _TimeField(
                label: 'Cue in',
                ms: b.cueInMs,
                onChanged: (ms) {
                  b.cueInMs = ms.clamp(0, (b.cueOutMs ?? _total) - 1000);
                  widget.onChanged();
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _TimeField(
                label: 'Cue out',
                ms: b.cueOutMs ?? _total,
                onChanged: (ms) {
                  // Поле показує час з точністю 0.1 с — значення біля кінця означає «до кінця треку».
                  b.cueOutMs = ms >= _total - 200 ? null : max(ms, b.cueInMs + 1000);
                  widget.onChanged();
                },
              ),
            ),
          ],
        ),
        if (wave == null)
          const _Hint('Хвиля з\'явиться після аналізу треку (потрібен ffmpeg). Cue-точки можна ввести вручну.')
        else
          _Hint(
            widget.block.kind == BlockKind.hold
                ? 'Відрізок між ручками зациклюється. Тягніть ручки мишкою.'
                : 'Тягніть ручки мишкою: трек почнеться з cue in і закінчиться на cue out.',
          ),
      ],
    );
  }
}

class _CuePainter extends CustomPainter {
  _CuePainter({
    required this.wave,
    required this.inFrac,
    required this.outFrac,
    required this.cues,
    required this.accent,
    required this.dim,
    required this.bg,
  });
  final Uint8List? wave;
  final double inFrac, outFrac;
  final List<double> cues;
  final Color accent, dim, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8));
    canvas.drawRRect(r, Paint()..color = bg);
    final w = wave;
    final bars = (size.width / 3).floor();
    final mid = size.height / 2;
    for (var i = 0; i < bars; i++) {
      final f = i / bars;
      var v = 0.35;
      if (w != null && w.isNotEmpty) {
        final s = (f * w.length).floor(), e = (((i + 1) / bars) * w.length).ceil().clamp(s + 1, w.length);
        var m = 0;
        for (var k = s; k < e; k++) {
          if (w[k] > m) m = w[k];
        }
        v = max(0.04, m / 255);
      }
      final inside = f >= inFrac && f <= outFrac;
      final h = v * (size.height - 10) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(i * 3.0 + 0.5, mid - h, i * 3.0 + 2.5, mid + h), const Radius.circular(1)),
        Paint()..color = inside ? accent.withValues(alpha: 0.85) : dim.withValues(alpha: 0.35),
      );
    }
    // Затемнення поза відрізком.
    final shade = Paint()..color = const Color(0x66000000);
    canvas.drawRect(Rect.fromLTWH(0, 0, inFrac * size.width, size.height), shade);
    canvas.drawRect(Rect.fromLTRB(outFrac * size.width, 0, size.width, size.height), shade);
    // Ручки.
    for (final x in [inFrac * size.width, outFrac * size.width]) {
      canvas.drawRect(Rect.fromLTWH(x - 1.5, 0, 3, size.height), Paint()..color = accent);
      canvas.drawCircle(Offset(x, 6), 6, Paint()..color = accent);
      canvas.drawCircle(Offset(x, size.height - 6), 6, Paint()..color = accent);
    }
    // Мітки ефектів.
    for (final q in cues) {
      final x = q * size.width;
      final p = Path()
        ..moveTo(x - 6, 0)
        ..lineTo(x + 6, 0)
        ..lineTo(x, 9)
        ..close();
      canvas.drawPath(p, Paint()..color = const Color(0xFFFF6B9A));
      canvas.drawRect(Rect.fromLTWH(x - 0.5, 0, 1, size.height), Paint()..color = const Color(0x99FF6B9A));
    }
  }

  @override
  bool shouldRepaint(_CuePainter o) =>
      o.inFrac != inFrac || o.outFrac != outFrac || o.wave != wave || o.cues.length != cues.length || o.accent != accent;
}

/// Ефекти в певний момент треку.
class _CueEffects extends StatelessWidget {
  const _CueEffects({required this.block, required this.song, required this.onChanged});
  final SetBlock block;
  final Song song;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final b = block;
    b.cues.sort((x, y) => x.atMs.compareTo(y.atMs));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text('Ефекти під час треку', style: TextStyle(color: c.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
            PillButton(
              label: 'Додати',
              icon: Icons.add_rounded,
              onTap: () async {
                final s = await pickSound(context, title: 'Ефект під час треку');
                if (s == null) return;
                b.cues.add(CueEffect(atMs: min(b.cueInMs + 30000, (b.cueOutMs ?? song.durationMs) - 1000), soundId: s.id));
                onChanged();
              },
            ),
          ],
        ),
        for (final q in b.cues)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                const Icon(Icons.campaign_rounded, size: 16, color: Color(0xFFFF6B9A)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 120,
                  child: _TimeField(
                    label: 'На',
                    ms: q.atMs,
                    dense: true,
                    onChanged: (ms) {
                      q.atMs = ms.clamp(0, song.durationMs);
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(app.party.sound(q.soundId)?.name ?? '—', style: TextStyle(color: c.text2))),
                IconBtn(Icons.close_rounded, size: 16, box: 28, onTap: () {
                  b.cues.remove(q);
                  onChanged();
                }),
              ],
            ),
          ),
      ],
    );
  }
}

// ======================= Дрібні поля =======================

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
  });
  final String label;
  final double value, min, max;
  final String Function(double) format;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Row(
      children: [
        SizedBox(width: 90, child: Text(label, style: TextStyle(color: c.text2, fontSize: 13))),
        Expanded(child: OwnNode(child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged))),
        SizedBox(
          width: 76,
          child: Text(format(value), textAlign: TextAlign.right, style: TextStyle(color: c.text, fontSize: 12.5)),
        ),
      ],
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch(this.title, this.sub, this.value, this.onChanged);
  final String title, sub;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: value,
      onChanged: onChanged,
      title: Text(title, style: TextStyle(color: c.text, fontSize: 13.5)),
      subtitle: Text(sub, style: TextStyle(color: c.text3, fontSize: 12)),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: TextStyle(color: context.c.text3, fontSize: 12, height: 1.4)),
  );
}

/// Поле часу «хв:сс» (або секунди).
class _TimeField extends StatefulWidget {
  const _TimeField({required this.label, required this.ms, required this.onChanged, this.dense = false});
  final String label;
  final int ms;
  final ValueChanged<int> onChanged;
  final bool dense;

  @override
  State<_TimeField> createState() => _TimeFieldState();
}

class _TimeFieldState extends State<_TimeField> {
  late final _ctl = TextEditingController(text: _fmt(widget.ms));
  final _focus = FocusNode();

  static String _fmt(int ms) {
    final s = ms / 1000;
    final m = s ~/ 60;
    final rest = s - m * 60;
    final secs = rest == rest.roundToDouble() ? rest.round().toString().padLeft(2, '0') : rest.toStringAsFixed(1).padLeft(4, '0');
    return '$m:$secs';
  }

  static int? _parse(String t) {
    final m = RegExp(r'^\s*(?:(\d+):)?(\d+(?:[.,]\d+)?)\s*$').firstMatch(t);
    if (m == null) return null;
    final min = int.tryParse(m.group(1) ?? '0') ?? 0;
    final sec = double.tryParse(m.group(2)!.replaceAll(',', '.')) ?? 0;
    return ((min * 60 + sec) * 1000).round();
  }

  @override
  void didUpdateWidget(_TimeField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _parse(_ctl.text) != widget.ms) _ctl.text = _fmt(widget.ms);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final v = _parse(_ctl.text);
    // Значення не змінилось (лише округлення відображення) — нічого не робимо.
    if (v != null && (v - widget.ms).abs() > 100) widget.onChanged(v);
    _ctl.text = _fmt(v ?? widget.ms);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => f ? null : _commit(),
      child: TextField(
        controller: _ctl,
        focusNode: _focus,
        decoration: InputDecoration(labelText: widget.label, isDense: true, hintText: '0:00'),
        style: TextStyle(fontSize: widget.dense ? 13 : 14, fontFeatures: const [FontFeature.tabularFigures()]),
        onSubmitted: (_) => _commit(),
      ),
    );
  }
}
