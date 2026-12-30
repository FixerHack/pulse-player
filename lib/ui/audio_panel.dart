import 'package:flutter/material.dart';

import '../audio/player_engine.dart';
import '../core/format.dart';
import '../services.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Пресети еквалайзера (10 смуг: 31 Гц … 16 кГц), dB.
const eqPresets = <String, List<double>>{
  'Рівний': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Бас': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Глибокий бас': [8, 7, 5, 2, -1, -1, 0, 0, 0, 0],
  'Високі': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Вокал': [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1],
  'Рок': [5, 4, 2, -1, -2, -1, 2, 3, 4, 4],
  'Поп': [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2],
  'Електроніка': [5, 4, 1, 0, -2, 1, 0, 2, 4, 5],
  'Хіп-хоп': [6, 5, 2, 3, -1, -1, 1, 0, 2, 3],
  'Джаз': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  'Класика': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
  'Акустика': [3, 3, 2, 1, 1, 1, 2, 2, 2, 1],
  'Навушники': [3, 2, 1, 0, -1, 0, 1, 2, 3, 2],
  'Тихо вночі': [-4, -3, -1, 0, 1, 2, 1, 0, -2, -3],
};

Future<void> showAudioPanel(BuildContext context) =>
    showDialog(context: context, builder: (_) => const _AudioPanel());

class _AudioPanel extends StatelessWidget {
  const _AudioPanel();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Dialog(
      child: SizedBox(
        width: 620,
        child: ListenableBuilder(
          listenable: Listenable.merge([app.settings, app.player]),
          builder: (context, _) {
            final s = app.settings;
            final p = app.player;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Звук',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
                      ),
                      const Spacer(),
                      IconBtn(Icons.close_rounded, onTap: () => Navigator.pop(context)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // ---- Еквалайзер ----
                  Row(
                    children: [
                      Text(
                        'Еквалайзер',
                        style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
                      ),
                      const SizedBox(width: 8),
                      Switch(value: s.eqEnabled, onChanged: (v) => s.update((x) => x.eqEnabled = v)),
                      const Spacer(),
                      OwnNode(
                        child: PopupMenuButton<String>(
                          tooltip: 'Пресети',
                          onSelected: (name) => s.update((x) {
                            x.eqPreset = name;
                            x.eqGains = [...eqPresets[name]!];
                            x.eqEnabled = true;
                          }),
                          itemBuilder: (_) => [
                            for (final n in eqPresets.keys)
                              PopupMenuItem(value: n, height: 34, child: Text(n)),
                          ],
                          child: Container(
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: c.surface2,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(s.eqPreset, style: TextStyle(fontSize: 13, color: c.text)),
                                Icon(Icons.expand_more_rounded, size: 18, color: c.text2),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Opacity(
                    opacity: s.eqEnabled ? 1 : 0.4,
                    child: SizedBox(
                      height: 190,
                      child: Row(
                        children: [
                          for (var i = 0; i < 10; i++)
                            Expanded(
                              child: Column(
                                children: [
                                  Text(
                                    '${s.eqGains[i] > 0 ? '+' : ''}${s.eqGains[i].toStringAsFixed(0)}',
                                    style: TextStyle(fontSize: 11, color: c.text2),
                                  ),
                                  Expanded(
                                    child: RotatedBox(
                                      quarterTurns: 3,
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          activeTrackColor: c.accent,
                                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                        ),
                                        child: OwnNode(
                                          child: Slider(
                                            min: -12,
                                            max: 12,
                                            divisions: 48,
                                            value: s.eqGains[i],
                                            onChanged: (v) => s.update((x) {
                                              x.eqGains = [...x.eqGains]..[i] = v;
                                              x.eqPreset = 'Свій';
                                              x.eqEnabled = true;
                                            }),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    _freq(PlayerEngine.eqFreqs[i]),
                                    style: TextStyle(fontSize: 11, color: c.text3),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Divider(color: c.border),
                  // ---- Гучність ----
                  _row(
                    context,
                    'Вирівнювання гучності',
                    'Тихі й гучні треки звучать однаково (після аналізу треку)'
                        '${p.current?.loudness != null && s.normalizeVolume ? ' · поточний: ${p.normalizationGain >= 0 ? '+' : ''}${p.normalizationGain.toStringAsFixed(1)} dB' : ''}',
                    Switch(
                      value: s.normalizeVolume,
                      onChanged: (v) => s.update((x) => x.normalizeVolume = v),
                    ),
                  ),
                  Divider(color: c.border),
                  // ---- Швидкість ----
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 170,
                          child: Text(
                            'Швидкість  ${s.speed.toStringAsFixed(2)}×',
                            style: TextStyle(fontSize: 14, color: c.text),
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(activeTrackColor: c.accent),
                            child: OwnNode(
                              child: Slider(
                                min: 0.5,
                                max: 2.0,
                                divisions: 30,
                                value: s.speed,
                                onChanged: (v) => s.update((x) => x.speed = (v * 20).round() / 20),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PillButton(label: '1×', onTap: () => s.update((x) => x.speed = 1.0)),
                      ],
                    ),
                  ),
                  _row(
                    context,
                    'Зберігати тон',
                    'Голос не стає «бурундучим» при прискоренні',
                    Switch(value: s.keepPitch, onChanged: (v) => s.update((x) => x.keepPitch = v)),
                  ),
                  Divider(color: c.border),
                  // ---- A–B ----
                  _row(
                    context,
                    'Повтор фрагмента A–B',
                    p.abA == null
                        ? 'Натисніть, щоб поставити точку A на поточній позиції'
                        : p.abB == null
                        ? 'A = ${formatDuration(p.abA!)}. Натисніть ще раз для точки B'
                        : 'Повторюється ${formatDuration(p.abA!)} – ${formatDuration(p.abB!)}',
                    PillButton(
                      label: p.abA == null ? 'Точка A' : (p.abB == null ? 'Точка B' : 'Скинути'),
                      onTap: p.current == null ? null : p.toggleAbLoop,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  static String _freq(int f) => f >= 1000 ? '${f ~/ 1000}k' : '$f';

  Widget _row(BuildContext context, String title, String sub, Widget trailing) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 14, color: c.text)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 12, color: c.text2)),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// Меню таймера сну.
Future<void> showSleepMenu(BuildContext context, Offset pos) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final p = app.player;
  final v = await showMenu<int>(
    context: context,
    position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      for (final m in const [5, 15, 30, 45, 60, 90])
        PopupMenuItem(value: m, height: 36, child: Text('Через $m хв')),
      const PopupMenuItem(value: -1, height: 36, child: Text('Після цього треку')),
      if (p.sleepAt != null || p.sleepAfterTrack)
        const PopupMenuItem(value: 0, height: 36, child: Text('Вимкнути таймер')),
    ],
  );
  if (v == null) return;
  if (v == 0) {
    p.setSleepTimer(null);
  } else if (v == -1) {
    p.setSleepTimer(null, endOfTrack: true);
  } else {
    p.setSleepTimer(Duration(minutes: v));
  }
  if (context.mounted) {
    toast(
      context,
      v == 0 ? 'Таймер сну вимкнено' : (v == -1 ? 'Зупинка після цього треку' : 'Зупинка через $v хв'),
    );
  }
}
