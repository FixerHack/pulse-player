import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Пошук схожих треків (однакові назва й виконавець, близька тривалість).
class DuplicatesPage extends StatelessWidget {
  const DuplicatesPage({super.key});

  /// Яку копію радимо залишити: кращий формат/бітрейт, потім більше прослуховувань.
  static Song best(List<Song> g) {
    int rank(Song s) {
      const lossless = {'flac', 'wav', 'aiff', 'aif', 'alac', 'ape', 'wv'};
      final q = lossless.contains(s.format) ? 100000 : (s.bitrate ?? 0) ~/ 1000;
      return q * 1000 + s.playCount;
    }

    return g.reduce((a, b) => rank(b) > rank(a) ? b : a);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final c = context.c;
        final groups = app.library.findDuplicates();
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageTitle(
                'Дублікати',
                subtitle: groups.isEmpty ? null : '${groups.length} груп схожих треків',
                trailing: groups.isEmpty
                    ? null
                    : PillButton(
                        label: 'Залишити найкращі в усіх',
                        icon: Icons.auto_fix_high_rounded,
                        primary: true,
                        onTap: () async {
                          final n = groups.fold<int>(0, (a, g) => a + g.length - 1);
                          if (!await confirm(
                            context,
                            title: 'Об\'єднати всі дублікати?',
                            text:
                                'Буде видалено $n копій. У кожній групі лишиться трек найкращої якості, '
                                'а плейлисти, прослуховування й «улюблене» перейдуть на нього.',
                            action: 'Об\'єднати',
                          )) {
                            return;
                          }
                          for (final g in groups) {
                            final keep = best(g);
                            await app.library.mergeDuplicates(keep.id, [
                              for (final s in g)
                                if (s.id != keep.id) s.id,
                            ]);
                          }
                          if (context.mounted) toast(context, 'Видалено $n дублікатів');
                        },
                      ),
              ),
            ),
            if (groups.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.verified_outlined,
                  title: 'Дублікатів не знайдено',
                  text: 'Однакові файли не додаються двічі, а схожих треків\n(та сама пісня в іншому форматі) теж немає.',
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 32),
                sliver: SliverList.builder(
                  itemCount: groups.length,
                  itemBuilder: (context, i) {
                    final g = groups[i];
                    final rec = best(g);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.border),
                      ),
                      child: Column(
                        children: [
                          for (final s in g)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Cover(s.coverFile, size: 40, radius: 5, seed: s.id),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s.title, style: TextStyle(color: c.text, fontSize: 13.5)),
                                        Text(
                                          [
                                            displayArtist(s),
                                            s.format.toUpperCase(),
                                            if (s.bitrate != null) '${s.bitrate! ~/ 1000} kbps',
                                            formatMs(s.durationMs),
                                            formatBytes(s.fileSize),
                                            '${s.playCount}×',
                                          ].join(' · '),
                                          style: TextStyle(color: c.text2, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (s.id == rec.id)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: Text(
                                        'рекомендуємо',
                                        style: TextStyle(color: c.accent, fontSize: 12),
                                      ),
                                    ),
                                  IconBtn(
                                    Icons.play_arrow_rounded,
                                    tooltip: 'Послухати',
                                    onTap: () => app.player.playSongs([s.id]),
                                  ),
                                  PillButton(
                                    label: 'Залишити цей',
                                    onTap: () => app.library.mergeDuplicates(s.id, [
                                      for (final o in g)
                                        if (o.id != s.id) o.id,
                                    ]),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
