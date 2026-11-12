import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import 'common.dart';
import 'track_actions.dart';

enum SortKey { title, artist, album, duration, added, plays }

/// Дані, які переносяться при перетягуванні треків (наприклад, у плейлист).
class DraggedTracks {
  DraggedTracks(this.ids);
  final List<int> ids;
}

/// Список треків: виділення (Ctrl/Shift), подвійний клік — грати,
/// ПКМ — меню, перетягування в плейлисти, сортування за колонками,
/// а в плейлисті — зміна порядку.
class TrackList extends StatefulWidget {
  const TrackList({
    super.key,
    required this.songs,
    this.header,
    this.sortable = true,
    this.showAlbum = true,
    this.useTrackNumbers = false,
    this.playlistId,
    this.entryIds,
    this.emptyBuilder,
  });

  final List<Song> songs;
  final Widget? header;
  final bool sortable;
  final bool showAlbum;

  /// Для сторінки альбому: показувати номер треку з тегів.
  final bool useTrackNumbers;

  /// Для плейлиста: увімкнути зміну порядку та «прибрати з плейлиста».
  final int? playlistId;
  final List<int>? entryIds;
  final WidgetBuilder? emptyBuilder;

  @override
  State<TrackList> createState() => _TrackListState();
}

class _TrackListState extends State<TrackList> {
  SortKey? _sort;
  bool _asc = true;
  final Set<int> _selected = {};
  int? _anchor;
  final _focus = FocusNode();
  final _scroll = ScrollController();

  static const rowHeight = 56.0;

  List<Song> get _sorted {
    final list = [...widget.songs];
    final k = _sort;
    if (k == null) return list;
    int cmp(Song a, Song b) => switch (k) {
      SortKey.title => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      SortKey.artist => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
      SortKey.album => a.album.toLowerCase().compareTo(b.album.toLowerCase()),
      SortKey.duration => a.durationMs.compareTo(b.durationMs),
      SortKey.added => a.addedAt.compareTo(b.addedAt),
      SortKey.plays => a.playCount.compareTo(b.playCount),
    };
    list.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return list;
  }

  @override
  void didUpdateWidget(TrackList old) {
    super.didUpdateWidget(old);
    if (old.songs.length != widget.songs.length) {
      _selected.removeWhere((i) => i >= widget.songs.length);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSort(SortKey k) {
    setState(() {
      if (_sort == k) {
        if (_asc) {
          _asc = false;
        } else {
          _sort = null;
          _asc = true;
        }
      } else {
        _sort = k;
        _asc = k != SortKey.added && k != SortKey.plays;
      }
      _selected.clear();
    });
  }

  void _onTap(int i) {
    _focus.requestFocus();
    final keys = HardwareKeyboard.instance;
    setState(() {
      if (keys.isShiftPressed && _anchor != null) {
        final a = _anchor!, b = i;
        if (!keys.isControlPressed) _selected.clear();
        for (var k = a < b ? a : b; k <= (a < b ? b : a); k++) {
          _selected.add(k);
        }
      } else if (keys.isControlPressed) {
        _selected.contains(i) ? _selected.remove(i) : _selected.add(i);
        _anchor = i;
      } else {
        _selected
          ..clear()
          ..add(i);
        _anchor = i;
      }
    });
  }

  List<int> _selectionFor(int i, List<Song> sorted) {
    if (_selected.contains(i) && _selected.length > 1) {
      final idx = _selected.toList()..sort();
      return idx.where((k) => k < sorted.length).toList();
    }
    return [i];
  }

  void _play(List<Song> sorted, int i) {
    app.player.playSongs(sorted.map((s) => s.id).toList(), start: i);
  }

  void _menu(Offset pos, List<Song> sorted, int i) {
    if (!_selected.contains(i)) {
      setState(() {
        _selected
          ..clear()
          ..add(i);
        _anchor = i;
      });
    }
    final idx = _selectionFor(i, sorted);
    final entryIds = widget.entryIds;
    showTrackMenu(
      context,
      pos,
      [for (final k in idx) sorted[k]],
      playlistId: widget.playlistId,
      playlistEntryIds: entryIds == null || _sort != null ? null : [for (final k in idx) entryIds[k]],
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e, List<Song> sorted) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    if (ctrl && e.logicalKey == LogicalKeyboardKey.keyA) {
      setState(() => _selected.addAll(List.generate(sorted.length, (i) => i)));
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter && _selected.isNotEmpty) {
      _play(sorted, (_selected.toList()..sort()).first);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      setState(_selected.clear);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.delete &&
        _selected.isNotEmpty &&
        widget.playlistId != null &&
        widget.entryIds != null &&
        _sort == null) {
      final ids = [for (final k in _selected) widget.entryIds![k]];
      app.library.removeFromPlaylist(widget.playlistId!, ids);
      setState(_selected.clear);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final sorted = _sorted;
    final reorderable = widget.playlistId != null && _sort == null;
    return Focus(
      focusNode: _focus,
      onKeyEvent: (n, e) => _onKey(n, e, sorted),
      child: ListenableBuilder(
        listenable: app.player,
        builder: (context, _) {
          final currentId = app.player.current?.id;
          final compact = isCompact(context);
          final side = compact ? 4.0 : 24.0;
          return CustomScrollView(
            controller: _scroll,
            slivers: [
              if (widget.header != null) SliverToBoxAdapter(child: widget.header),
              if (sorted.isEmpty && widget.emptyBuilder != null)
                SliverFillRemaining(hasScrollBody: false, child: widget.emptyBuilder!(context))
              else ...[
                if (!compact)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: SliverToBoxAdapter(child: _header(context)),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 4, side, 32),
                  sliver: reorderable
                      ? SliverReorderableList(
                          itemCount: sorted.length,
                          itemExtent: rowHeight,
                          onReorderItem: (a, b) {
                            app.library.reorderPlaylist(widget.playlistId!, a, b);
                            setState(_selected.clear);
                          },
                          proxyDecorator: (child, i, anim) => Material(
                            color: context.c.surface2,
                            elevation: 6,
                            borderRadius: BorderRadius.circular(8),
                            child: child,
                          ),
                          itemBuilder: (context, i) => KeyedSubtree(
                            key: ValueKey(widget.entryIds![i]),
                            child: _row(context, sorted, i, currentId, reorderable: true),
                          ),
                        )
                      : SliverFixedExtentList(
                          itemExtent: rowHeight,
                          delegate: SliverChildBuilderDelegate(
                            (context, i) => _row(context, sorted, i, currentId),
                            childCount: sorted.length,
                          ),
                        ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context) {
    final c = context.c;
    Widget h(String label, SortKey? k, {TextAlign align = TextAlign.left}) {
      final active = k != null && _sort == k;
      final text = Row(
        mainAxisAlignment: align == TextAlign.right ? MainAxisAlignment.end : MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
              color: active ? c.text : c.text3,
            ),
          ),
          if (active)
            Icon(_asc ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 18, color: c.text),
        ],
      );
      if (k == null || !widget.sortable) return text;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: () => _onSort(k), child: text),
      );
    }

    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          SizedBox(width: 36, child: Center(child: h('#', null))),
          const SizedBox(width: 12),
          Expanded(flex: 5, child: h('НАЗВА', SortKey.title)),
          if (widget.showAlbum) Expanded(flex: 3, child: h('АЛЬБОМ', SortKey.album)),
          if (widget.sortable) SizedBox(width: 90, child: h('ДОДАНО', SortKey.added)),
          const SizedBox(width: 40),
          SizedBox(
            width: 56,
            child: Align(
              alignment: Alignment.centerRight,
              child: h('ЧАС', SortKey.duration, align: TextAlign.right),
            ),
          ),
          const SizedBox(width: 36),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, List<Song> sorted, int i, int? currentId, {bool reorderable = false}) {
    final s = sorted[i];
    final c = context.c;
    final isCurrent = s.id == currentId;
    final selected = _selected.contains(i);
    // Телефон: тап — грати, довге натискання — меню; без колонок альбому й дати.
    final compact = isCompact(context);
    final showAlbum = widget.showAlbum && !compact;
    final showAdded = widget.sortable && !compact;

    Widget content = HoverBox(
      selected: selected,
      onTap: compact ? () => _play(sorted, i) : () => _onTap(i),
      onDoubleTap: compact ? null : () => _play(sorted, i),
      onSecondaryTapDown: (d) => _menu(d.globalPosition, sorted, i),
      onLongPress: compact ? () => _menu(Offset.zero, sorted, i) : null,
      builder: (context, hover) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            // На телефоні номер не показуємо (крім альбомів) — поточний трек видно за кольором назви.
            if (!compact || widget.useTrackNumbers) ...[
              SizedBox(
                width: 36,
                child: Center(
                  child: hover && !compact
                      ? GestureDetector(
                          onTap: () => isCurrent ? app.player.playPause() : _play(sorted, i),
                          child: Icon(
                            isCurrent && app.player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 20,
                            color: c.text,
                          ),
                        )
                      : isCurrent
                      ? PlayingBars(playing: app.player.playing, color: c.accent)
                      : Text(
                          widget.useTrackNumbers && s.trackNo != null ? '${s.trackNo}' : '${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            color: c.text3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 5,
              child: Row(
                children: [
                  if (!widget.useTrackNumbers) ...[
                    Cover(s.coverFile, size: 40, radius: 5, seed: s.album.isEmpty ? s.id : s.album),
                    const SizedBox(width: 12),
                  ],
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
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: isCurrent ? c.accent : c.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _Link(
                          text: displayArtist(s),
                          onTap: s.artist.isEmpty ? null : () => app.nav.go(ArtistRoute(s.artist)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (showAlbum)
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: _Link(
                    text: s.album,
                    onTap: s.album.isEmpty
                        ? null
                        : () => app.nav.go(AlbumRoute(Album.albumKey(s.album, albumArtistOf(s)))),
                  ),
                ),
              ),
            if (showAdded)
              SizedBox(
                width: 90,
                child: Text(_date(s.addedAt), style: TextStyle(fontSize: 12, color: c.text3)),
              ),
            SizedBox(
              width: compact && !s.liked ? 0 : 40,
              child: (hover || s.liked)
                  ? IconBtn(
                      s.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      size: 17,
                      box: 30,
                      color: s.liked ? c.accent : null,
                      onTap: () => app.library.setLiked(s.id, !s.liked),
                    )
                  : null,
            ),
            SizedBox(
              width: 56,
              child: Text(
                s.durationMs > 0 ? formatMs(s.durationMs) : '—',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  color: c.text2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            SizedBox(
              width: 36,
              child: hover || compact
                  ? Builder(
                      builder: (ctx) => IconBtn(
                        Icons.more_horiz_rounded,
                        size: 18,
                        box: 30,
                        onTap: () {
                          final box = ctx.findRenderObject() as RenderBox;
                          _menu(box.localToGlobal(box.size.bottomLeft(Offset.zero)), sorted, i);
                        },
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );

    // Перетягування треків у плейлист на бічній панелі.
    List<int> dragIds() => [for (final k in _selectionFor(i, sorted)) sorted[k].id];
    // На сенсорному екрані перетягування заважало б прокрутці.
    if (!compact) {
      content = Draggable<DraggedTracks>(
        data: DraggedTracks(dragIds()),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: _DragChip(count: dragIds().length, title: s.title),
        child: content,
      );
    }

    if (reorderable) {
      content = Row(
        children: [
          ReorderableDragStartListener(
            index: i,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: SizedBox(
                width: 20,
                height: rowHeight,
                child: Icon(Icons.drag_indicator_rounded, size: 16, color: c.text3),
              ),
            ),
          ),
          Expanded(child: content),
        ],
      );
    }
    return SizedBox(height: rowHeight, child: content);
  }

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
}

class _Link extends StatefulWidget {
  const _Link({required this.text, this.onTap});
  final String text;
  final VoidCallback? onTap;

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12.5,
        color: _hover ? c.text : c.text2,
        decoration: _hover ? TextDecoration.underline : null,
        decorationColor: c.text2,
      ),
    );
    if (widget.onTap == null) return t;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(onTap: widget.onTap, child: t),
    );
  }
}

class _DragChip extends StatelessWidget {
  const _DragChip({required this.count, required this.title});
  final int count;
  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: Colors.transparent,
      child: Transform.translate(
        offset: const Offset(12, 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: c.accent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [BoxShadow(blurRadius: 12, color: Colors.black38)],
          ),
          child: Text(
            count == 1 ? title : '$count треків',
            style: TextStyle(color: c.onAccent, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

/// Анімовані «еквалайзерні» стовпчики для треку, що грає.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key, required this.playing, required this.color});
  final bool playing;
  final Color color;

  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _a.repeat();
  }

  @override
  void didUpdateWidget(PlayingBars old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_a.isAnimating) _a.repeat();
    if (!widget.playing && _a.isAnimating) _a.stop();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _a,
      builder: (_, _) {
        final t = _a.value * 2 * math.pi;
        double h(double phase) => widget.playing ? 4 + 10 * (0.5 + 0.5 * math.sin(t + phase)).abs() : 4;
        return SizedBox(
          width: 16,
          height: 14,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final ph in const [0.0, 2.1, 4.2])
                Container(
                  width: 3,
                  height: h(ph),
                  decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(1.5)),
                ),
            ],
          ),
        );
      },
    );
  }
}
