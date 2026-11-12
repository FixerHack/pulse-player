import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../data/library.dart';
import '../services.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/player_bar.dart';

/// Компактне вікно поверх інших: обкладинка, назва, керування, прогрес.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      backgroundColor: c.sidebar,
      body: DragToMoveArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([app.player, app.library]),
          builder: (context, _) {
            final p = app.player;
            final s = p.current;
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Cover(
                        s?.coverFile,
                        size: 64,
                        radius: 8,
                        seed: s?.album.isEmpty ?? true ? s?.id : s?.album,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s?.title ?? 'Нічого не грає',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
                            ),
                            Text(
                              s == null ? '' : displayArtist(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.text2),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                IconBtn(
                                  Icons.skip_previous_rounded,
                                  size: 20,
                                  box: 30,
                                  onTap: s == null ? null : p.previous,
                                ),
                                const SizedBox(width: 4),
                                PlayButton(playing: p.playing, onTap: p.playPause, size: 30),
                                const SizedBox(width: 4),
                                IconBtn(
                                  Icons.skip_next_rounded,
                                  size: 20,
                                  box: 30,
                                  onTap: p.hasNext ? p.next : null,
                                ),
                                IconBtn(
                                  s?.liked ?? false ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                  size: 16,
                                  box: 28,
                                  color: s?.liked ?? false ? c.accent : null,
                                  onTap: s == null ? null : () => app.library.setLiked(s.id, !s.liked),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Column(
                        children: [
                          IconBtn(
                            Icons.open_in_full_rounded,
                            size: 15,
                            box: 28,
                            tooltip: 'Повний режим (Ctrl+M)',
                            onTap: () => app.system.setMiniMode(false),
                          ),
                          IconBtn(
                            Icons.close_rounded,
                            size: 15,
                            box: 28,
                            tooltip: 'Закрити',
                            onTap: () => windowManager.close(),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Spacer(),
                  const SeekBar(showTimes: false, waveHeight: 14),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
