import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../data/db.dart';
import '../../data/library.dart';
import '../../data/smart.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/track_list.dart';
import 'library_pages.dart';

class SmartPlaylistPage extends StatelessWidget {
  const SmartPlaylistPage({super.key, required this.id});
  final int id;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.library,
      builder: (context, _) {
        final row = app.library.smartPlaylists.where((p) => p.id == id).firstOrNull;
        if (row == null) {
          return const EmptyState(icon: Icons.auto_awesome_outlined, title: 'Плейлист не знайдено');
        }
        final songs = app.library.smartSongs(row);
        final rules = SmartRules.parse(row.rules);
        final total = songs.fold<int>(0, (a, s) => a + s.durationMs);
        return TrackList(
          key: ValueKey('sp$id'),
          songs: songs,
          header: HeroHeader(
            kind: 'Розумний плейлист',
            title: row.name,
            onTitleTap: () => editSmartPlaylist(context, row),
            meta: [
              _describe(rules),
              if (songs.isNotEmpty) tracksCount(songs.length),
              if (songs.isNotEmpty) formatLongDuration(Duration(milliseconds: total)),
            ].join(' · '),
            cover: PlaylistMosaic(songs: songs, size: 200),
            actions: PlayButtons(
              ids: songs.map((s) => s.id).toList(),
              extra: [
                const SizedBox(width: 8),
                IconBtn(
                  Icons.tune_rounded,
                  tooltip: 'Змінити правила',
                  onTap: () => editSmartPlaylist(context, row),
                ),
                IconBtn(
                  Icons.ios_share_rounded,
                  tooltip: 'Експорт у M3U',
                  onTap: songs.isEmpty ? null : () => exportM3uDialog(context, row.name, songs),
                ),
                IconBtn(
                  Icons.playlist_add_rounded,
                  tooltip: 'Зберегти як звичайний плейлист',
                  onTap: songs.isEmpty
                      ? null
                      : () async {
                          final n = await promptText(
                            context,
                            title: 'Зберегти як плейлист',
                            initial: row.name,
                            action: 'Створити',
                          );
                          if (n != null) await app.library.createPlaylist(n, songs.map((s) => s.id).toList());
                        },
                ),
                IconBtn(
                  Icons.delete_outline_rounded,
                  tooltip: 'Видалити',
                  onTap: () async {
                    if (await confirm(
                      context,
                      title: 'Видалити розумний плейлист?',
                      text: '«${row.name}» буде видалено. Треки залишаться.',
                    )) {
                      app.nav.go(const HomeRoute());
                      await app.library.deleteSmartPlaylist(id);
                    }
                  },
                ),
              ],
            ),
          ),
          emptyBuilder: (context) => const EmptyState(
            icon: Icons.auto_awesome_outlined,
            title: 'Жоден трек не підходить',
            text: 'Плейлист оновлюється сам, щойно з\'являться треки за цими правилами.',
          ),
        );
      },
    );
  }

  static String _describe(SmartRules r) {
    if (r.conds.isEmpty) return 'усі треки';
    final parts = r.conds.map((c) {
      final v = switch (c.op.type) {
        SmartType.bool => '',
        SmartType.date when c.op == SmartOp.never => '',
        SmartType.date => ' ${c.value} дн.',
        _ => ' «${c.value}»',
      };
      return '${c.field.label.toLowerCase()} ${c.op.label}$v';
    });
    return parts.join(r.matchAll ? ' і ' : ' або ');
  }
}

/// Створення (row == null) або редагування розумного плейлиста.
Future<void> editSmartPlaylist(BuildContext context, SmartPlaylistRow? row) async {
  final result = await showDialog<(String, SmartRules)>(
    context: context,
    builder: (_) => _SmartEditor(
      name: row?.name ?? '',
      rules: row == null
          ? SmartRules(conds: [SmartCond(SmartField.genre, SmartOp.contains, '')])
          : SmartRules.parse(row.rules),
    ),
  );
  if (result == null) return;
  if (row == null) {
    final id = await app.library.createSmartPlaylist(result.$1, result.$2);
    app.nav.go(SmartPlaylistRoute(id));
  } else {
    await app.library.updateSmartPlaylist(row.id, result.$1, result.$2);
  }
}

class _SmartEditor extends StatefulWidget {
  const _SmartEditor({required this.name, required this.rules});
  final String name;
  final SmartRules rules;

  @override
  State<_SmartEditor> createState() => _SmartEditorState();
}

class _SmartEditorState extends State<_SmartEditor> {
  late final _name = TextEditingController(text: widget.name);
  late final SmartRules _r = widget.rules.copy();
  late final _limit = TextEditingController(text: _r.limit?.toString() ?? '');
  final _valueCtls = <SmartCond, TextEditingController>{};

  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    for (final c in _valueCtls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(SmartCond c) =>
      _valueCtls.putIfAbsent(c, () => TextEditingController(text: c.value));

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final compact = isCompact(context);
    final preview = _r.apply(app.library.songs).length;
    Widget dropdown<T>(T value, List<T> items, String Function(T) label, ValueChanged<T> onChanged) =>
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(8)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              dropdownColor: c.surface2,
              borderRadius: BorderRadius.circular(10),
              style: TextStyle(fontSize: 13, color: c.text),
              items: [for (final i in items) DropdownMenuItem(value: i, child: Text(label(i)))],
              onChanged: (v) => v == null ? null : setState(() => onChanged(v)),
            ),
          ),
        );

    // Телефон: поле й умова в одному рядку, значення — під ними.
    Widget condRow(List<Widget> what, List<Widget> value) => compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: what),
              ),
              const SizedBox(height: 6),
              Row(children: value),
            ],
          )
        : Row(children: [...what, ...value]);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 16 : 40, vertical: 24),
      child: SizedBox(
        width: 680,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.name.isEmpty ? 'Новий розумний плейлист' : 'Розумний плейлист',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Назва'),
              ),
              const SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 6,
                children: [
                  Text('Треки, що відповідають ', style: TextStyle(color: c.text2, fontSize: 13)),
                  dropdown<bool>(
                    _r.matchAll,
                    const [true, false],
                    (v) => v ? 'усім умовам' : 'будь-якій умові',
                    (v) => _r.matchAll = v,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final cond in _r.conds)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: condRow(
                            [
                              dropdown<SmartField>(cond.field, SmartField.values, (f) => f.label, (f) {
                                cond.field = f;
                                if (cond.op.type != f.type) cond.op = SmartOp.forType(f.type).first;
                              }),
                              const SizedBox(width: 8),
                              dropdown<SmartOp>(
                                cond.op,
                                SmartOp.forType(cond.field.type),
                                (o) => o.label,
                                (o) => cond.op = o,
                              ),
                              const SizedBox(width: 8),
                            ],
                            [
                              if (cond.field.type != SmartType.bool && cond.op != SmartOp.never)
                                Expanded(
                                  child: SizedBox(
                                    height: 36,
                                    child: TextField(
                                      controller: _ctl(cond),
                                      keyboardType: cond.field.type == SmartType.text
                                          ? null
                                          : TextInputType.number,
                                      inputFormatters: cond.field.type == SmartType.text
                                          ? null
                                          : [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                                      decoration: InputDecoration(
                                        hintText: cond.field.type == SmartType.date ? 'днів' : 'значення',
                                      ),
                                      onChanged: (v) => setState(() => cond.value = v),
                                    ),
                                  ),
                                )
                              else
                                const Spacer(),
                              IconBtn(
                                Icons.close_rounded,
                                size: 16,
                                onTap: () => setState(() => _r.conds.remove(cond)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: PillButton(
                  label: 'Додати умову',
                  icon: Icons.add_rounded,
                  onTap: () => setState(() => _r.conds.add(SmartCond(SmartField.artist, SmartOp.contains))),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 8,
                children: [
                  Text('Порядок ', style: TextStyle(color: c.text2, fontSize: 13)),
                  dropdown<SmartSort>(_r.sort, SmartSort.values, (s) => s.label, (s) => _r.sort = s),
                  const SizedBox(width: 16),
                  Text('Не більше ', style: TextStyle(color: c.text2, fontSize: 13)),
                  SizedBox(
                    width: 80,
                    height: 36,
                    child: TextField(
                      controller: _limit,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(hintText: '∞'),
                      onChanged: (v) => setState(() => _r.limit = int.tryParse(v)),
                    ),
                  ),
                  Text(' треків', style: TextStyle(color: c.text2, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Зараз підходить: ${tracksCount(preview)}',
                      style: TextStyle(color: c.text3, fontSize: 12),
                    ),
                  ),
                  PillButton(label: 'Скасувати', onTap: () => Navigator.pop(context)),
                  const SizedBox(width: 8),
                  PillButton(
                    label: 'Зберегти',
                    primary: true,
                    onTap: () {
                      final n = _name.text.trim();
                      if (n.isEmpty) return;
                      Navigator.pop(context, (n, _r));
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
