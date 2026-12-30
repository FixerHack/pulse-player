import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _Period {
  week('7 днів', 7),
  month('30 днів', 30),
  year('Рік', 365),
  all('Весь час', 36500);

  const _Period(this.label, this.days);
  final String label;
  final int days;
}

/// Статистика прослуховувань: час, топи, активність за годинами й днями.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  _Period _period = _Period.month;
  List<PlayRecord>? _records;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final period = _period;
    final r = await app.library.historySince(DateTime.now().subtract(Duration(days: period.days)));
    // Поки читали, період могли перемкнути.
    if (mounted && period == _period) setState(() => _records = r);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final recs = _records;
    final lib = app.library;
    final compact = isCompact(context);
    final periods = SegmentedButton<_Period>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: c.border),
        selectedBackgroundColor: c.accent.withValues(alpha: 0.2),
      ),
      segments: [for (final p in _Period.values) ButtonSegment(value: p, label: Text(p.label))],
      selected: {_period},
      onSelectionChanged: (v) {
        setState(() {
          _period = v.first;
          _records = null;
        });
        _load();
      },
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        PageTitle('Статистика', subtitle: 'Скільки й що ви слухаєте', trailing: compact ? null : periods),
        if (compact)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: periods,
          ),
        if (recs == null)
          const Padding(
            padding: EdgeInsets.all(60),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (recs.isEmpty)
          const SizedBox(
            height: 360,
            child: EmptyState(
              icon: Icons.insights_outlined,
              title: 'Ще немає даних',
              text: 'Статистика збирається під час прослуховування.\nПослухайте трохи музики й поверніться сюди.',
            ),
          )
        else
          ..._content(context, recs, lib),
      ],
    );
  }

  List<Widget> _content(BuildContext context, List<PlayRecord> recs, Library lib) {
    final c = context.c;
    final totalMs = recs.fold<int>(0, (a, r) => a + r.listenedMs);
    final trackPlays = <int, int>{};
    final trackMs = <int, int>{};
    final artistMs = <String, int>{};
    final albumMs = <String, int>{};
    final byHour = List<int>.filled(24, 0);
    final days = min(_period.days, 30);
    final byDay = List<int>.filled(days, 0);
    final today = DateTime.now();
    final day0 = DateTime(today.year, today.month, today.day).subtract(Duration(days: days - 1));
    for (final r in recs) {
      final s = lib.byId[r.trackId];
      trackPlays[r.trackId] = (trackPlays[r.trackId] ?? 0) + 1;
      trackMs[r.trackId] = (trackMs[r.trackId] ?? 0) + r.listenedMs;
      if (s != null) {
        final a = s.artist.isEmpty ? 'Невідомий виконавець' : s.artist;
        artistMs[a] = (artistMs[a] ?? 0) + r.listenedMs;
        if (s.album.isNotEmpty) {
          final k = Album.albumKey(s.album, albumArtistOf(s));
          albumMs[k] = (albumMs[k] ?? 0) + r.listenedMs;
        }
      }
      final local = r.playedAt.toLocal();
      byHour[local.hour] += r.listenedMs;
      final d = DateTime(local.year, local.month, local.day).difference(day0).inDays;
      if (d >= 0 && d < days) byDay[d] += r.listenedMs;
    }
    final topTracks = trackPlays.keys.where(lib.byId.containsKey).toList()
      ..sort((a, b) => trackPlays[b]!.compareTo(trackPlays[a]!));
    final topArtists = artistMs.keys.toList()..sort((a, b) => artistMs[b]!.compareTo(artistMs[a]!));
    final topAlbums = albumMs.keys.where((k) => lib.findAlbum(k) != null).toList()
      ..sort((a, b) => albumMs[b]!.compareTo(albumMs[a]!));
    final topSong = topTracks.isEmpty ? null : lib.byId[topTracks.first];
    final peakHour = byHour.indexOf(byHour.reduce(max));

    final compact = isCompact(context);

    // Колонки поруч на комп'ютері, одна під одною на телефоні.
    Widget columns(List<Widget> items, {double gap = 16}) => compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[if (i > 0) SizedBox(height: gap), items[i]],
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) SizedBox(width: gap),
                Expanded(child: items[i]),
              ],
            ],
          );

    Widget stat(String value, String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: c.text),
            ),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 12, color: c.text2)),
          ],
        ),
      ),
    );

    return [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: hpad(context)),
        child: Wrap(
          runSpacing: 12,
          children: [
            // 4 картки в ряд або 2×2 на телефоні.
            Row(
              children: [
                stat(formatLongDuration(Duration(milliseconds: totalMs)), 'прослухано'),
                const SizedBox(width: 12),
                stat('${recs.length}', 'прослуховувань'),
                if (!compact) ...[
                  const SizedBox(width: 12),
                  stat('${trackPlays.length}', 'різних треків'),
                  const SizedBox(width: 12),
                  stat('$peakHour:00', 'улюблена година'),
                ],
              ],
            ),
            if (compact)
              Row(
                children: [
                  stat('${trackPlays.length}', 'різних треків'),
                  const SizedBox(width: 12),
                  stat('$peakHour:00', 'улюблена година'),
                ],
              ),
          ],
        ),
      ),
      if (topSong != null)
        Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 16, hpad(context), 0),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                colors: [c.accent.withValues(alpha: 0.35), c.accent.withValues(alpha: 0.05)],
              ),
            ),
            child: Row(
              children: [
                Cover(topSong.coverFile, size: compact ? 64 : 96, radius: 10, seed: topSong.id),
                SizedBox(width: compact ? 14 : 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ТРЕК №1 · ${_period.label.toUpperCase()}',
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 1,
                          fontWeight: FontWeight.w700,
                          color: c.text2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        topSong.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 18 : 24,
                          fontWeight: FontWeight.w800,
                          color: c.text,
                        ),
                      ),
                      Text(
                        '${displayArtist(topSong)} · ${trackPlays[topSong.id]} разів',
                        style: TextStyle(fontSize: 13, color: c.text2),
                      ),
                    ],
                  ),
                ),
                if (compact)
                  IconBtn(
                    Icons.play_circle_fill_rounded,
                    size: 40,
                    box: 48,
                    color: c.accent,
                    onTap: () => app.player.playSongs(topTracks.take(50).toList(), shuffled: false),
                  )
                else
                  PillButton(
                    label: 'Грати топ',
                    icon: Icons.play_arrow_rounded,
                    primary: true,
                    onTap: () => app.player.playSongs(topTracks.take(50).toList(), shuffled: false),
                  ),
              ],
            ),
          ),
        ),
      _section(
        context,
        'Активність за днями',
        _Bars(
          values: byDay,
          color: c.accent,
          labels: [
            for (var i = 0; i < days; i++)
              i % max(1, days ~/ 6) == 0
                  ? '${day0.add(Duration(days: i)).day}.${day0.add(Duration(days: i)).month.toString().padLeft(2, '0')}'
                  : '',
          ],
        ),
      ),
      _section(
        context,
        'За годинами доби',
        _Bars(values: byHour, color: c.accent, labels: [for (var h = 0; h < 24; h++) h % 3 == 0 ? '$h' : '']),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(hpad(context), 20, hpad(context), 0),
        child: columns([
          _TopList(
            title: 'Топ треків',
            items: [
              for (final id in topTracks.take(10))
                _TopItem(
                  lib.byId[id]!.title,
                  '${displayArtist(lib.byId[id]!)} · ${trackPlays[id]}×',
                  lib.byId[id]!.coverFile,
                  () => app.player.playSongs([id]),
                ),
            ],
          ),
          _TopList(
            title: 'Топ виконавців',
            items: [
              for (final a in topArtists.take(10))
                _TopItem(
                  a,
                  formatLongDuration(Duration(milliseconds: artistMs[a]!)),
                  lib.findArtist(a == 'Невідомий виконавець' ? '' : a)?.coverFile,
                  () => app.nav.go(ArtistRoute(a == 'Невідомий виконавець' ? '' : a)),
                  round: true,
                ),
            ],
          ),
          _TopList(
            title: 'Топ альбомів',
            items: [
              for (final k in topAlbums.take(10))
                _TopItem(
                  lib.findAlbum(k)!.name,
                  formatLongDuration(Duration(milliseconds: albumMs[k]!)),
                  lib.findAlbum(k)!.coverFile,
                  () => app.nav.go(AlbumRoute(k)),
                ),
            ],
          ),
        ]),
      ),
    ];
  }

  Widget _section(BuildContext context, String title, Widget child) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.fromLTRB(hpad(context), 20, hpad(context), 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(fontWeight: FontWeight.w700, color: c.text),
            ),
            const SizedBox(height: 14),
            SizedBox(height: 120, child: child),
          ],
        ),
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.values, required this.color, required this.labels});
  final List<int> values;
  final Color color;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final peak = values.fold<int>(1, max);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            child: OwnNode(
              child: Tooltip(
                message: formatLongDuration(Duration(milliseconds: values[i])),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FractionallySizedBox(
                        heightFactor: max(0.02, values[i] / peak),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: values[i] == 0
                                ? c.surface2
                                : color.withValues(alpha: 0.4 + 0.6 * values[i] / peak),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 14,
                      child: Text(
                        labels[i],
                        style: TextStyle(fontSize: 10, color: c.text3),
                        overflow: TextOverflow.visible,
                        softWrap: false,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TopItem {
  _TopItem(this.title, this.sub, this.cover, this.onTap, {this.round = false});
  final String title, sub;
  final String? cover;
  final VoidCallback onTap;
  final bool round;
}

class _TopList extends StatelessWidget {
  const _TopList({required this.title, required this.items});
  final String title;
  final List<_TopItem> items;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: c.text),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < items.length; i++)
          HoverBox(
            onTap: items[i].onTap,
            builder: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: Text('${i + 1}', style: TextStyle(color: c.text3, fontSize: 12)),
                  ),
                  Cover(items[i].cover, size: 36, radius: items[i].round ? 18 : 5, seed: items[i].title),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          items[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: c.text),
                        ),
                        Text(
                          items[i].sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.text2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
