import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../theme.dart';
import 'common.dart';
import 'track_actions.dart';

/// Права панель «Черга»: що грає зараз і що далі (з перетягуванням).
class QueuePanel extends StatelessWidget {
  const QueuePanel({super.key, this.transparent = false, this.showHeader = true, this.width = 340});

  /// Ширина панелі; null — на всю доступну ширину (телефон).
  final double? width;

  /// Заголовок «Черга» (у повноекранному режимі його замінюють вкладки).
  final bool showHeader;

  /// У повноекранному режимі панель лежить поверх розмитого фону.
  final bool transparent;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: transparent ? Colors.transparent : c.sidebar,
        border: transparent ? null : Border(left: BorderSide(color: c.border)),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([app.player, app.library]),
        builder: (context, _) {
          final p = app.player;
          final cur = p.current;
          final start = p.index + 1;
          final count = p.queue.length - start;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
                child: Row(
                  children: [
                    if (showHeader)
                      Text(
                        'Черга',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text),
                      ),
                    const Spacer(),
                    if (count > 0)
                      IconBtn(
                        Icons.playlist_add_rounded,
                        size: 19,
                        tooltip: 'Зберегти чергу як плейлист',
                        onTap: () async {
                          final name = await promptText(
                            context,
                            title: 'Зберегти чергу',
                            hint: 'Назва плейлиста',
                            action: 'Створити',
                          );
                          if (name != null) await app.library.createPlaylist(name, [...p.queue]);
                        },
                      ),
                    if (count > 0)
                      IconBtn(
                        Icons.clear_all_rounded,
                        size: 19,
                        tooltip: 'Очистити «Далі»',
                        onTap: p.clearUpNext,
                      ),
                  ],
                ),
              ),
              if (cur == null)
                Expanded(
                  child: EmptyState(
                    icon: Icons.queue_music_rounded,
                    title: 'Черга порожня',
                    text: 'Увімкніть трек або додайте\nщось через «Додати в чергу».',
                  ),
                )
              else ...[
                _label(context, 'ЗАРАЗ ГРАЄ'),
                _QueueRow(index: p.index, current: true),
                const SizedBox(height: 10),
                _label(context, count > 0 ? 'ДАЛІ · ${tracksCount(count)}' : 'ДАЛІ'),
                Expanded(
                  child: count == 0
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            'Після цього треку нічого немає.',
                            style: TextStyle(color: c.text3, fontSize: 13),
                          ),
                        )
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                          itemCount: count,
                          itemExtent: 56,
                          proxyDecorator: (child, i, a) => Material(
                            color: c.surface2,
                            borderRadius: BorderRadius.circular(8),
                            elevation: 6,
                            child: child,
                          ),
                          onReorderItem: (a, b) {
                            p.moveInQueue(start + a, start + b);
                          },
                          itemBuilder: (context, i) {
                            final key = ValueKey('q${start + i}_${p.queue[start + i]}');
                            final row = _QueueRow(index: start + i);
                            // Телефон: перетягування — довгим натисканням, інакше список не прокрутити.
                            return isCompact(context)
                                ? ReorderableDelayedDragStartListener(key: key, index: i, child: row)
                                : ReorderableDragStartListener(key: key, index: i, child: row);
                          },
                        ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _label(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
    child: Text(
      t,
      style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: context.c.text3),
    ),
  );
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({required this.index, this.current = false});
  final int index;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final p = app.player;
    final s = app.library.byId[p.queue[index]];
    if (s == null) return const SizedBox(height: 56);
    final compact = isCompact(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: current ? 8 : 0),
      child: HoverBox(
        onDoubleTap: compact ? null : () => p.jumpTo(index),
        // На телефоні подвійний тап незручний — вистачає одного.
        onTap: compact ? () => p.jumpTo(index) : null,
        onSecondaryTapDown: (d) =>
            showTrackMenu(context, d.globalPosition, [s], queueIndex: current ? null : index),
        builder: (context, hover) => SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Cover(s.coverFile, size: 40, radius: 5, seed: s.album.isEmpty ? s.id : s.album),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: current ? c.accent : c.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        displayArtist(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.text2),
                      ),
                    ],
                  ),
                ),
                if (compact || !hover || current)
                  Text(
                    s.durationMs > 0 ? formatMs(s.durationMs) : '',
                    style: TextStyle(fontSize: 12, color: c.text3),
                  ),
                // На телефоні наведення немає — кнопка видна завжди.
                if ((compact || hover) && !current)
                  IconBtn(
                    Icons.close_rounded,
                    size: compact ? 18 : 16,
                    box: compact ? 40 : 28,
                    tooltip: compact ? null : 'Прибрати',
                    onTap: () => p.removeFromQueue(index),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
