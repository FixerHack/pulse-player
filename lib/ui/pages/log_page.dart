import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/log.dart';
import '../../core/paths.dart';
import '../../core/platform.dart';
import '../../sync/pulse_archive.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _Filter { all, problems, downloads }

/// Журнал подій: що робили yt-dlp, ffmpeg, аналізатор, синхронізація — і всі помилки.
class LogPage extends StatefulWidget {
  const LogPage({super.key});

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  _Filter _filter = _Filter.all;
  final _scroll = ScrollController();
  bool _follow = true;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _match(LogEntry e) => switch (_filter) {
    _Filter.all => true,
    _Filter.problems => e.level != LogLevel.info,
    _Filter.downloads => const {'download', 'yt-dlp', 'tools'}.contains(e.tag),
  };

  String _text() => AppLog.instance.entries.where(_match).map((e) => e.line).join('\n');

  Future<void> _save() async {
    final name = 'pulse-log-${DateTime.now().millisecondsSinceEpoch}.txt';
    final tmp = p.join(AppPaths.temp.path, name);
    await File(tmp).writeAsString(AppLog.instance.dump());
    final where = await PulseArchive.saveToDownloads(tmp, name);
    await File(tmp).delete();
    if (mounted) toast(context, 'Збережено: $where');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: AppLog.instance,
      builder: (context, _) {
        final items = AppLog.instance.entries.where(_match).toList();
        if (_follow) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
          });
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageTitle(
              'Журнал',
              subtitle: 'Скопіюйте й надішліть, якщо щось не працює. Паролів і особистих даних тут немає.',
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (f, label) in const [
                    (_Filter.all, 'Усе'),
                    (_Filter.problems, 'Помилки'),
                    (_Filter.downloads, 'Завантаження'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  PillButton(
                    label: 'Копіювати',
                    icon: Icons.copy_rounded,
                    primary: true,
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: _text()));
                      if (context.mounted) toast(context, 'Журнал скопійовано');
                    },
                  ),
                  if (isAndroid)
                    PillButton(label: 'Зберегти у файл', icon: Icons.save_alt_rounded, onTap: _save)
                  else
                    PillButton(
                      label: 'Відкрити папку',
                      icon: Icons.folder_open_outlined,
                      onTap: () => Process.run('explorer.exe', ['/select,', AppLog.instance.filePath]),
                    ),
                  PillButton(label: 'Очистити', onTap: AppLog.instance.clear),
                ],
              ),
            ),
            Expanded(
              child: Container(
                margin: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 16),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.border),
                ),
                child: items.isEmpty
                    ? Center(
                        child: Text('Поки порожньо', style: TextStyle(color: c.text3)),
                      )
                    : NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          // Користувач прокрутив угору — не тягнемо його донизу.
                          if (n is UserScrollNotification) {
                            _follow = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;
                          }
                          return false;
                        },
                        child: SelectionArea(
                          child: ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.all(12),
                            itemCount: items.length,
                            itemBuilder: (context, i) {
                              final e = items[i];
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 1.5),
                                child: Text(
                                  e.line,
                                  style: TextStyle(
                                    fontFamily: 'Consolas',
                                    fontFamilyFallback: const ['monospace', 'Courier New'],
                                    fontSize: 12,
                                    height: 1.35,
                                    color: switch (e.level) {
                                      LogLevel.info => c.text2,
                                      LogLevel.warn => const Color(0xFFE0B341),
                                      LogLevel.error => c.danger,
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}
