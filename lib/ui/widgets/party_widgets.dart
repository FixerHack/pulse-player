import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../../core/format.dart';
import '../../data/db.dart';
import '../../party/party_set.dart';
import '../../party/sounds.dart';
import '../../services.dart';
import '../theme.dart';
import 'common.dart';

/// QR-код (білі «тихі зони» — щоб камера телефона впевнено його читала навіть на темному фоні).
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 200});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final img = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.06),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(size * 0.06)),
      child: CustomPaint(painter: _QrPainter(img)),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.img);
  final QrImage img;

  @override
  void paint(Canvas canvas, Size size) {
    final n = img.moduleCount;
    final cell = size.width / n;
    final paint = Paint()..color = const Color(0xFF111015);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (img.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.4, cell + 0.4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.img != img;
}

/// Вибір треків з бібліотеки (з пошуком). [multi] — кілька одразу.
Future<List<Song>?> pickSongs(BuildContext context, {bool multi = true, String title = 'Додати треки'}) {
  return showDialog<List<Song>>(context: context, builder: (_) => _SongPicker(multi: multi, title: title));
}

class _SongPicker extends StatefulWidget {
  const _SongPicker({required this.multi, required this.title});
  final bool multi;
  final String title;

  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> {
  String _q = '';
  final List<Song> _picked = [];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final words = _q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final list = app.library.songs
        .where((s) => words.every('${s.title} ${s.artist} ${s.album}'.toLowerCase().contains))
        .take(300)
        .toList();
    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
                    ),
                  ),
                  if (widget.multi && _picked.isNotEmpty)
                    Text('Обрано: ${_picked.length}', style: TextStyle(color: c.accent, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Пошук у бібліотеці', prefixIcon: Icon(Icons.search_rounded)),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: list.isEmpty
                    ? Center(child: Text('Нічого не знайдено', style: TextStyle(color: c.text3)))
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final s = list[i];
                          final sel = _picked.contains(s);
                          return HoverBox(
                            selected: sel,
                            onTap: () {
                              if (!widget.multi) return Navigator.pop(context, [s]);
                              setState(() => sel ? _picked.remove(s) : _picked.add(s));
                            },
                            builder: (_, _) => Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Row(
                                children: [
                                  Cover(s.coverFile, size: 38, seed: s.id),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontSize: 13.5)),
                                        Text(
                                          [s.artist, if (s.bpm != null) '${s.bpm!.round()} BPM', ?s.musicalKey].where((x) => x.isNotEmpty).join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: c.text3, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(formatMs(s.durationMs), style: TextStyle(color: c.text3, fontSize: 12)),
                                  if (widget.multi) ...[
                                    const SizedBox(width: 10),
                                    Icon(
                                      sel ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                                      size: 20,
                                      color: sel ? c.accent : c.text3,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              if (widget.multi) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    PillButton(label: 'Скасувати', onTap: () => Navigator.pop(context)),
                    const SizedBox(width: 8),
                    PillButton(
                      label: 'Додати',
                      primary: true,
                      onTap: _picked.isEmpty ? null : () => Navigator.pop(context, _picked),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Вибір звуку (ефекту) зі списку.
Future<PartySound?> pickSound(BuildContext context, {String title = 'Ефект'}) {
  return showDialog<PartySound>(
    context: context,
    builder: (ctx) {
      final c = ctx.c;
      return SimpleDialog(
        backgroundColor: c.surface,
        title: Text(title),
        children: [
          for (final s in app.party.sounds)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Row(
                children: [
                  Icon(s.builtIn ? Icons.graphic_eq_rounded : Icons.mic_rounded, size: 18, color: c.text3),
                  const SizedBox(width: 12),
                  Expanded(child: Text(s.name, style: TextStyle(color: c.text))),
                  IconBtn(Icons.play_arrow_rounded, size: 18, box: 30, tooltip: 'Прослухати', onTap: () => app.partyEngine.playSound(s.id)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// Кольорова мітка типу блоку.
(IconData, String, Color) blockLook(BlockKind k) => switch (k) {
  BlockKind.track => (Icons.music_note_rounded, 'Трек', const Color(0xFF8B7CFF)),
  BlockKind.pause => (Icons.hourglass_empty_rounded, 'Пауза', const Color(0xFF6F8BA4)),
  BlockKind.hold => (Icons.pan_tool_rounded, 'Утримання', const Color(0xFFFFB547)),
  BlockKind.effect => (Icons.campaign_rounded, 'Ефект', const Color(0xFFFF6B9A)),
  BlockKind.transition => (Icons.swap_horiz_rounded, 'Перехід', const Color(0xFF4FC3D1)),
  BlockKind.announce => (Icons.record_voice_over_rounded, 'Оголошення', const Color(0xFF4FD18B)),
};

/// Короткий опис блоку для списків і live-екрана.
String blockTitle(SetBlock b) {
  final store = app.party;
  return switch (b.kind) {
    BlockKind.track => store.song(b.songHash)?.title ?? 'Трек відсутній у бібліотеці',
    BlockKind.pause => 'Пауза ${formatMs(b.durationMs)}',
    BlockKind.hold => store.song(b.songHash) != null ? 'Утримання: ${store.song(b.songHash)!.title}' : 'Утримання (тиша)',
    BlockKind.effect => store.sound(b.soundId)?.name ?? 'Ефект',
    BlockKind.transition => switch (b.transition) {
      TransitionKind.cut => 'Різкий перехід',
      TransitionKind.crossfade => 'Crossfade ${(b.durationMs / 1000).toStringAsFixed(1)} с',
      TransitionKind.fadeOutPause =>
        'Fade out ${(b.durationMs / 1000).toStringAsFixed(1)} с → пауза ${(b.pauseMs / 1000).toStringAsFixed(1)} с',
    },
    BlockKind.announce => store.sound(b.soundId)?.name ?? 'Оголошення',
  };
}
