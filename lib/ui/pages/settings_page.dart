import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/format.dart';
import '../../core/paths.dart';
import '../../core/android_glue.dart';
import '../../core/settings.dart';
import '../../online/online.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../audio_panel.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int? _librarySize;
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    _computeSize();
  }

  Future<void> _computeSize() async {
    var total = 0;
    try {
      await for (final e in AppPaths.songs.list()) {
        if (e is File) total += await e.length();
      }
    } catch (_) {}
    if (mounted) setState(() => _librarySize = total);
  }

  /// Переносить усі файли бібліотеки в нову папку.
  Future<void> _moveLibrary() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Обрати');
    if (dir == null || !mounted) return;
    if (p.equals(dir, AppPaths.songs.path)) return;
    final ok = await confirm(
      context,
      title: 'Перенести бібліотеку?',
      text: 'Усі файли з «${AppPaths.songs.path}» буде переміщено в «$dir».',
      action: 'Перенести',
      danger: false,
    );
    if (!ok) return;
    setState(() => _moving = true);
    final old = AppPaths.songs;
    try {
      await Directory(dir).create(recursive: true);
      await for (final e in old.list()) {
        if (e is! File) continue;
        final dest = p.join(dir, p.basename(e.path));
        try {
          await e.rename(dest);
        } on FileSystemException {
          // Інший диск — копіюємо й видаляємо.
          await e.copy(dest);
          await e.delete();
        }
      }
      await AppPaths.setSongsDir(dir);
      app.settings.update((s) => s.songsDir = dir);
      if (mounted) toast(context, 'Бібліотеку перенесено');
    } catch (e) {
      if (mounted) toast(context, 'Не вдалося перенести: $e');
    } finally {
      if (mounted) setState(() => _moving = false);
      _computeSize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.tools, app.library]),
      builder: (context, _) {
        final s = app.settings;
        return ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const PageTitle('Налаштування'),
            _Section('Вигляд', [
              _Row(
                title: 'Тема',
                wide: true,
                child: SegmentedButton<AppThemeMode>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: c.border),
                    selectedBackgroundColor: c.accent.withValues(alpha: 0.2),
                  ),
                  segments: const [
                    ButtonSegment(value: AppThemeMode.dark, label: Text('Темна')),
                    ButtonSegment(value: AppThemeMode.light, label: Text('Світла')),
                    ButtonSegment(value: AppThemeMode.system, label: Text('Як у системі')),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) => s.update((x) => x.themeMode = v.first),
                ),
              ),
              _Row(
                title: 'Колір з обкладинки',
                subtitle: 'Акцентний колір інтерфейсу підлаштовується під трек, що грає',
                child: Switch(
                  value: s.accentFromCover,
                  onChanged: (v) => s.update((x) => x.accentFromCover = v),
                ),
              ),
              _Row(
                title: 'Фон у кольорі обкладинки',
                subtitle: 'Легкий відтінок кольору треку зверху сторінок',
                child: Switch(
                  value: s.tintBackground,
                  onChanged: (v) => s.update((x) => x.tintBackground = v),
                ),
              ),
            ]),
            if (isDesktop)
              _Section('Поведінка', [
                _Row(
                  title: 'Згортати в трей при закритті',
                  subtitle: 'Музика продовжить грати, а плеєр сховається біля годинника',
                  child: Switch(value: s.closeToTray, onChanged: (v) => s.update((x) => x.closeToTray = v)),
                ),
              ]),
            _Section('Бібліотека', [
              if (isAndroid)
                _Row(
                  title: 'Музика з телефону',
                  subtitle:
                      'Скопіювати в Pulse усі аудіофайли, що вже є на телефоні. Дублікати не додаються.',
                  child: PillButton(
                    label: 'Імпортувати',
                    icon: Icons.phone_android_rounded,
                    onTap: () async {
                      final r = await AndroidGlue.importDeviceMusic();
                      if (!context.mounted) return;
                      toast(
                        context,
                        r == null
                            ? 'Немає доступу до музики на телефоні'
                            : 'Додано: ${r.added} · уже були: ${r.duplicates}',
                      );
                    },
                  ),
                ),
              _Row(
                title: 'Папка з треками',
                subtitle:
                    '${AppPaths.songs.path}\n'
                    '${tracksCount(app.library.songs.length)}'
                    '${_librarySize != null ? ' · ${formatBytes(_librarySize!)}' : ''}',
                child: !isDesktop
                    ? const SizedBox()
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PillButton(
                            label: 'Відкрити',
                            icon: Icons.folder_open_outlined,
                            onTap: () => Process.run('explorer.exe', [AppPaths.songs.path]),
                          ),
                          const SizedBox(width: 8),
                          PillButton(
                            label: _moving ? 'Перенесення…' : 'Змінити…',
                            onTap: _moving ? null : _moveLibrary,
                          ),
                        ],
                      ),
              ),
              _Row(
                title: 'Як це працює',
                subtitle:
                    'Кожен доданий файл копіюється в цю папку. Якщо видалити оригінал, '
                    'трек залишиться в плеєрі. Однакові файли не дублюються.',
                child: const SizedBox(),
              ),
            ]),
            _Section('Завантаження', [
              if (isAndroid) const _AndroidToolsRow(),
              _Row(
                title: 'Шукати заміну для недоступних треків',
                subtitle:
                    'Якщо відео з плейлиста видалене чи приватне — знайти той самий трек на YouTube '
                    '(перевіряються назва й тривалість)',
                child: Switch(
                  value: s.findReplacements,
                  onChanged: (v) => s.update((x) => x.findReplacements = v),
                ),
              ),
              _Row(
                title: 'Формат за замовчуванням',
                child: DropdownButton<DownloadFormat>(
                  value: s.downloadFormat,
                  underline: const SizedBox(),
                  borderRadius: BorderRadius.circular(10),
                  dropdownColor: c.surface2,
                  items: [
                    for (final f in DownloadFormat.values) DropdownMenuItem(value: f, child: Text(f.label)),
                  ],
                  onChanged: (v) => v == null ? null : s.update((x) => x.downloadFormat = v),
                ),
              ),
              _Row(
                title: 'yt-dlp',
                subtitle: app.tools.hasYtDlp
                    ? 'Встановлено${s.ytDlpUpdatedAt != null ? ' · перевірено ${_ago(s.ytDlpUpdatedAt!)}' : ''}'
                    : 'Завантажиться автоматично під час першого завантаження',
                child: PillButton(
                  label: app.tools.hasYtDlp ? 'Оновити' : 'Встановити',
                  onTap: app.tools.status != null ? null : () => app.tools.updateYtDlpNow(),
                ),
              ),
              if (isDesktop)
                _Row(
                  title: 'ffmpeg',
                  subtitle: app.tools.hasFfmpeg
                      ? 'Встановлено'
                      : 'Потрібен для конвертації в MP3/Opus/FLAC (~100 МБ)',
                  child: app.tools.hasFfmpeg
                      ? Icon(Icons.check_circle_rounded, color: c.accent)
                      : PillButton(
                          label: 'Встановити',
                          onTap: app.tools.status != null ? null : () => app.tools.ensureFfmpeg(),
                        ),
                ),
              if (app.tools.status != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(app.tools.status!, style: TextStyle(fontSize: 12, color: c.text2)),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: app.tools.progress, color: c.accent, minHeight: 3),
                    ],
                  ),
                ),
            ]),
            _Section('Звук', [
              _Row(
                title: 'Еквалайзер, швидкість, A–B повтор',
                subtitle: s.eqEnabled ? 'Еквалайзер: ${s.eqPreset}' : 'Еквалайзер вимкнено',
                child: PillButton(
                  label: 'Відкрити',
                  icon: Icons.tune_rounded,
                  onTap: () => showAudioPanel(context),
                ),
              ),
              _Row(
                title: 'Вирівнювання гучності',
                subtitle: 'Усі треки звучать приблизно однаково гучно (потрібен аналіз треків)',
                child: Switch(
                  value: s.normalizeVolume,
                  onChanged: (v) => s.update((x) => x.normalizeVolume = v),
                ),
              ),
            ]),
            ListenableBuilder(
              listenable: app.analyzer,
              builder: (context, _) => _Section('Аналіз треків', [
                _Row(
                  title: 'Аналізувати треки',
                  subtitle: !app.tools.hasFfmpeg && isDesktop
                      ? 'Хвильова форма, BPM, тональність, гучність і візуалізатор. Потрібен ffmpeg (~100 МБ).'
                      : app.analyzer.currentId != null
                      ? 'Аналіз… залишилось ${app.analyzer.pending}'
                      : 'Усі треки проаналізовано',
                  child: !app.tools.hasFfmpeg && isDesktop
                      ? PillButton(
                          label: 'Встановити ffmpeg',
                          primary: true,
                          onTap: app.tools.status != null
                              ? null
                              : () {
                                  s.update((x) => x.analyzeTracks = true);
                                  app.tools.ensureFfmpeg();
                                },
                        )
                      : Switch(
                          value: s.analyzeTracks,
                          onChanged: (v) => s.update((x) => x.analyzeTracks = v),
                        ),
                ),
                _Row(
                  title: 'Хвильова форма замість смуги прогресу',
                  child: Switch(
                    value: s.waveformSeekbar,
                    onChanged: (v) => s.update((x) => x.waveformSeekbar = v),
                  ),
                ),
                _Row(
                  title: 'Шукати й показувати відео в плеєрі',
                  child: Switch(value: s.showVideo, onChanged: (v) => s.update((x) => x.showVideo = v)),
                ),
              ]),
            ),
            ListenableBuilder(
              listenable: app.online,
              builder: (context, _) => _Section('Онлайн-дані', [
                _Row(
                  title: 'Шукати тексти пісень',
                  subtitle:
                      'LRCLIB — безкоштовна база синхронізованих текстів. Надсилаються назва й виконавець.',
                  child: Switch(value: s.fetchLyrics, onChanged: (v) => s.update((x) => x.fetchLyrics = v)),
                ),
                _Row(
                  title: 'Покращити обкладинки з YouTube',
                  subtitle: 'Замінює дрібні мініатюри завантажених треків на обкладинки альбомів 1200×1200',
                  child: PillButton(
                    label: 'Покращити',
                    icon: Icons.hd_outlined,
                    onTap: app.online.coversBusy
                        ? null
                        : () async {
                            final n = await app.online.upgradeYoutubeCovers();
                            if (context.mounted) toast(context, 'Оновлено обкладинок: $n');
                          },
                  ),
                ),
                _Row(
                  title: 'Знайти відсутні обкладинки',
                  subtitle: app.online.coversBusy
                      ? 'Пошук… ${app.online.coversDone} / ${app.online.coversTotal}'
                      : 'Через iTunes Search для треків без обкладинки '
                            '(${app.library.songs.where((x) => x.coverFile == null).length})',
                  child: PillButton(
                    label: 'Знайти',
                    icon: Icons.image_search_rounded,
                    onTap: app.online.coversBusy
                        ? null
                        : () async {
                            final n = await app.online.findMissingCovers();
                            if (context.mounted) toast(context, 'Знайдено обкладинок: $n');
                          },
                  ),
                ),
              ]),
            ),
            if (isDesktop)
              ListenableBuilder(
                listenable: Listenable.merge([app.system, app.discord.status]),
                builder: (context, _) => _Section('Інтеграції', [
                  _Row(
                    title: 'Глобальні гарячі клавіші',
                    subtitle: s.globalHotkeys && !app.system.hotkeysActive
                        ? 'Комбінації зайняті іншою програмою'
                        : 'Працюють, навіть коли плеєр згорнуто (Ctrl+Alt+…)',
                    child: Switch(
                      value: s.globalHotkeys,
                      onChanged: (v) => s.update((x) => x.globalHotkeys = v),
                    ),
                  ),
                  _Row(
                    title: 'Discord: «Слухає …»',
                    subtitle:
                        'Статус: ${app.discord.status.value}. Потрібен Application ID з '
                        'discord.com/developers/applications (створіть застосунок «Pulse»).',
                    child: Switch(
                      value: s.discordEnabled,
                      onChanged: (v) => s.update((x) => x.discordEnabled = v),
                    ),
                  ),
                  if (s.discordEnabled)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      child: TextFormField(
                        initialValue: s.discordAppId,
                        decoration: const InputDecoration(labelText: 'Discord Application ID'),
                        onChanged: (v) => s.update((x) => x.discordAppId = v.trim()),
                      ),
                    ),
                ]),
              ),
            _Section('Обслуговування', [
              _Row(
                title: 'Журнал',
                subtitle: 'Що робили завантаження, аналіз і синхронізація — і всі помилки. Знадобиться, якщо щось не працює.',
                child: PillButton(label: 'Відкрити', onTap: () => app.nav.go(const LogRoute())),
              ),
              _Row(
                title: 'Дублікати',
                subtitle: 'Та сама пісня в різних файлах або форматах',
                child: PillButton(label: 'Знайти', onTap: () => app.nav.go(const DuplicatesRoute())),
              ),
              _Row(
                title: 'Архів і синхронізація',
                subtitle:
                    'Файл .pulse з усією музикою й налаштуваннями або синхронізація з телефоном по Wi-Fi',
                child: PillButton(label: 'Відкрити', onTap: () => app.nav.go(const SyncRoute())),
              ),
            ]),
            if (isDesktop)
              _Section('Гарячі клавіші', [
                for (final (k, v) in const [
                  ('Пробіл', 'Відтворення / пауза'),
                  ('Ctrl + K', 'Командна палітра: дії й пошук'),
                  ('Ctrl + → / ←', 'Наступний / попередній трек'),
                  ('Ctrl + ↑ / ↓', 'Гучність'),
                  ('Ctrl + F', 'Пошук'),
                  ('Ctrl + L', 'Текст пісні'),
                  ('Ctrl + M', 'Міні-плеєр'),
                  ('Ctrl + O', 'Додати файли'),
                  ('Ctrl + Q', 'Черга'),
                  ('Ctrl + S', 'Перемішування'),
                  ('Ctrl + R', 'Режим повтору'),
                  ('Ctrl + V', 'Вставити посилання для завантаження'),
                  ('Esc', 'Закрити повноекранний режим'),
                  ('Ctrl + Alt + Пробіл', 'Глобально: відтворення / пауза'),
                  ('Ctrl + Alt + → / ←', 'Глобально: наступний / попередній'),
                  ('Ctrl + Alt + ↑ / ↓', 'Глобально: гучність'),
                  ('Ctrl + Alt + L', 'Глобально: в улюблені'),
                  ('Ctrl + Alt + P', 'Глобально: показати плеєр'),
                ])
                  _Row(
                    title: v,
                    child: Text(k, style: TextStyle(color: c.text2, fontSize: 13)),
                  ),
              ]),
            Padding(
              padding: EdgeInsets.fromLTRB(hpad(context), 24, hpad(context), 0),
              child: Text('Pulse $appVersion', style: TextStyle(color: c.text3, fontSize: 12)),
            ),
          ],
        );
      },
    );
  }

  static String _ago(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'щойно';
    if (diff.inHours < 1) return '${diff.inMinutes} хв тому';
    if (diff.inDays < 1) return '${diff.inHours} год тому';
    return '${diff.inDays} дн тому';
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.fromLTRB(hpad(context), 12, hpad(context), 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title.toUpperCase(),
              style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: c.text3),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: c.border),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.subtitle,
    required this.child,
    this.subtitleColor,
    this.wide = false,
  });
  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget child;

  /// На телефоні широкий елемент стає під назвою.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final below = wide && isCompact(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isCompact(context) ? 14 : 20, vertical: 14),
      child: Flex(
        direction: below ? Axis.vertical : Axis.horizontal,
        mainAxisSize: below ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: below ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Flexible(
            fit: below ? FlexFit.loose : FlexFit.tight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 14, color: c.text)),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: subtitleColor ?? c.text2, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16, height: 10),
          child,
        ],
      ),
    );
  }
}

/// Android: стан вбудованих yt-dlp, ffmpeg і QuickJS — з причиною помилки й повтором.
class _AndroidToolsRow extends StatelessWidget {
  const _AndroidToolsRow();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AndroidToolsState>(
      valueListenable: Tools.androidState,
      builder: (context, st, _) {
        final c = context.c;
        final (sub, color) = switch (st) {
          AndroidToolsState.idle => ('Ще не підготовлено — це відбудеться автоматично.', c.text2),
          AndroidToolsState.preparing => ('Розпакування… перший раз це триває до хвилини.', c.text2),
          AndroidToolsState.ready => (
            'Готово: yt-dlp, ffmpeg${Tools.hasJsRuntime ? ', QuickJS' : ''}. Нічого встановлювати не треба.',
            c.accent,
          ),
          AndroidToolsState.failed => ('Помилка: ${Tools.androidError ?? 'невідома'}', c.danger),
        };
        return _Row(
          title: 'Завантажувач (вбудований)',
          subtitle: sub,
          subtitleColor: color,
          child: st == AndroidToolsState.preparing
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                )
              : PillButton(
                  label: st == AndroidToolsState.ready ? 'Оновити yt-dlp' : 'Повторити',
                  onTap: () async {
                    if (st == AndroidToolsState.ready) {
                      toast(context, 'Оновлення yt-dlp…');
                      await Tools.updateYtDlp();
                      if (context.mounted) toast(context, 'yt-dlp оновлено');
                    } else {
                      await Tools.ensureAndroid();
                    }
                  },
                ),
        );
      },
    );
  }
}
