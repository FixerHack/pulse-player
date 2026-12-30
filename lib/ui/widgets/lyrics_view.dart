import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/db.dart';
import '../../online/online.dart';
import '../../services.dart';
import '../theme.dart';
import 'common.dart';

/// Текст пісні: синхронізований (підсвічування рядка, клік — перемотування) або звичайний.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.song});
  final Song song;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  Lyrics? _lyrics;
  bool _loading = true;
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  int _active = -1;
  bool _userScrolling = false;
  Timer? _scrollTimer;

  @override
  void initState() {
    super.initState();
    _load();
    app.player.positionNotifier.addListener(_onPosition);
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id || old.song.lyrics != widget.song.lyrics) _load();
  }

  @override
  void dispose() {
    app.player.positionNotifier.removeListener(_onPosition);
    _scrollTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _active = -1;
      _keys.clear();
    });
    final l = await app.online.lyricsFor(widget.song, force: force);
    if (!mounted) return;
    setState(() {
      _lyrics = l;
      _loading = false;
    });
    // Одразу показуємо рядок, що звучить, а не початок пісні.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onPosition();
    });
  }

  void _onPosition() {
    final l = _lyrics;
    if (l == null || !l.synced) return;
    // Невеликий випередження — рядок підсвічується в момент, коли його співають.
    final pos = app.player.positionNotifier.value + const Duration(milliseconds: 250);
    var idx = -1;
    for (var i = 0; i < l.lines.length; i++) {
      if (l.lines[i].time <= pos) {
        idx = i;
      } else {
        break;
      }
    }
    if (idx == _active) return;
    setState(() => _active = idx);
    if (idx >= 0 && !_userScrolling) {
      final ctx = _keys[idx]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
        ),
      );
    }
    final l = _lyrics;
    if (l == null || (l.plain.isEmpty && l.lines.isEmpty)) {
      return EmptyState(
        icon: Icons.lyrics_outlined,
        title: 'Текст не знайдено',
        text: app.settings.fetchLyrics
            ? 'Його немає в тегах файлу і в базі LRCLIB.'
            : 'Онлайн-пошук текстів вимкнено в налаштуваннях.',
        action: PillButton(
          label: 'Шукати ще раз',
          icon: Icons.refresh_rounded,
          onTap: () => _load(force: true),
        ),
      );
    }
    if (!l.synced) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
        child: Text(l.plain, style: TextStyle(fontSize: 16, height: 1.7, color: c.text)),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // Якщо користувач гортає сам — не заважаємо автопрокруткою кілька секунд.
        if (n is UserScrollNotification) {
          _userScrolling = true;
          _scrollTimer?.cancel();
          _scrollTimer = Timer(const Duration(seconds: 4), () => _userScrolling = false);
        }
        return false;
      },
      // Не ListView.builder: до непобудованого рядка неможливо прокрутити.
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(20, 120, 20, 240),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(l.lines.length, (i) {
            final line = l.lines[i];
            final active = i == _active;
            final past = i < _active;
            return MouseRegion(
              key: _keys.putIfAbsent(i, GlobalKey.new),
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => app.player.seek(line.time),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 250),
                  style: TextStyle(
                    fontSize: active ? 24 : 20,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Segoe UI Variable Text',
                    color: active ? c.text : (past ? c.text3 : c.text2.withValues(alpha: 0.7)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(line.text.isEmpty ? '♪' : line.text),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
