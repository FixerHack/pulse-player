import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/settings.dart';
import '../../download/downloader.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../nav.dart';
import '../theme.dart';
import '../dialogs.dart';
import '../widgets/common.dart';
import 'online_search.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final _url = TextEditingController();
  final _focus = FocusNode();
  late DownloadFormat _format = app.settings.downloadFormat;

  @override
  void initState() {
    super.initState();
    _takePending();
    app.nav.addListener(_takePending);
    _url.addListener(_onText);
  }

  /// У полі не посилання, а назва — шукаємо в інтернеті.
  String _query = '';

  bool _hasText = false;

  void _onText() {
    final t = _url.text.trim();
    final q = t.length < 2 || Downloader.extractUrl(t) != null || t.contains('://') ? '' : t;
    // Для вставленого посилання пошуку немає, але кнопка очищення має з'явитися.
    if (q == _query && t.isNotEmpty == _hasText) return;
    setState(() {
      _query = q;
      _hasText = t.isNotEmpty;
    });
  }

  void _takePending() {
    final u = app.nav.pendingUrl;
    if (u != null) {
      final start = app.nav.pendingStart;
      app.nav.pendingUrl = null;
      app.nav.pendingStart = false;
      _url.text = u;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) start ? _submit() : _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    app.nav.removeListener(_takePending);
    _url.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_url.text.trim().isEmpty) {
      final clip = Downloader.extractUrl((await Clipboard.getData('text/plain'))?.text);
      if (clip == null || !mounted) return;
      _url.text = clip;
    }
    // Назва: результати пошуку вже показані нижче.
    if (_query.isNotEmpty) return;
    final text = Downloader.extractUrl(_url.text) ?? _url.text.trim();
    bool? whole;
    if (Downloader.hasPlaylistChoice(text)) {
      whole = await _askPlaylist(Downloader.isRadioMix(text));
      if (whole == null || !mounted) return;
    }
    _url.clear();
    await app.downloader.addUrl(text, format: _format, wholePlaylist: whole);
  }

  /// Посилання на трек усередині плейлиста: качати лише трек чи весь плейлист?
  Future<bool?> _askPlaylist(bool radio) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Це трек із плейлиста'),
      content: Text(
        radio
            ? 'Посилання з міксу/радіо YouTube. Мікс — це автоматична добірка (до ~50 треків).'
            : 'Завантажити лише цей трек чи весь плейлист?',
        style: TextStyle(color: ctx.c.text2, fontSize: 13),
      ),
      actions: [
        PillButton(label: 'Лише трек', onTap: () => Navigator.pop(ctx, false)),
        PillButton(
          label: radio ? 'Весь мікс' : 'Весь плейлист',
          primary: true,
          onTap: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: Listenable.merge([app.downloader, app.tools]),
      builder: (context, _) {
        final d = app.downloader;
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageTitle(
                'Завантаження',
                subtitle: 'YouTube, SoundCloud, Spotify, Bandcamp та ще сотні сайтів',
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(hpad(context), 0, hpad(context), 8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.border),
                  ),
                  child: Flex(
                    // Телефон: поле, формат і кнопка — одне під одним.
                    direction: isCompact(context) ? Axis.vertical : Axis.horizontal,
                    mainAxisSize: isCompact(context) ? MainAxisSize.min : MainAxisSize.max,
                    crossAxisAlignment: isCompact(context)
                        ? CrossAxisAlignment.stretch
                        : CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        fit: isCompact(context) ? FlexFit.loose : FlexFit.tight,
                        child: TextField(
                          controller: _url,
                          focusNode: _focus,
                          autofocus: !isCompact(context),
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            hintText: 'Назва пісні або посилання…',
                            prefixIcon: Icon(
                              _query.isEmpty ? Icons.link_rounded : Icons.search_rounded,
                              size: 18,
                              color: c.text3,
                            ),
                            suffixIcon: _url.text.isEmpty
                                ? null
                                : IconBtn(Icons.close_rounded, size: 16, onTap: _url.clear),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12, height: 10),
                      _FormatPicker(
                        value: _format,
                        onChanged: (f) {
                          setState(() => _format = f);
                          app.settings.update((s) => s.downloadFormat = f);
                        },
                      ),
                      const SizedBox(width: 12, height: 10),
                      if (_query.isEmpty)
                        PillButton(
                          label: d.analyzing ? 'Аналіз…' : 'Завантажити',
                          icon: Icons.download_rounded,
                          primary: true,
                          onTap: d.analyzing ? null : _submit,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (d.analyzeInfo != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hpad(context) + 4, 4, hpad(context), 4),
                  child: Text(d.analyzeInfo!, style: TextStyle(color: c.accent, fontSize: 13)),
                ),
              ),
            if (d.restoring || d.restoreInfo != null || d.clipSongs.isNotEmpty)
              SliverToBoxAdapter(child: _RestoreCard(d)),
            for (final g in _playlistGroups(d)) SliverToBoxAdapter(child: _PlaylistProgress(group: g)),
            if (d.analyzeError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hpad(context) + 4, 4, hpad(context), 4),
                  child: Text(d.analyzeError!, style: TextStyle(color: c.danger, fontSize: 13)),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(hpad(context) + 4, 6, hpad(context), 12),
                child: Text(
                  '${isDesktop ? 'Ctrl+V будь-де у плеєрі вставляє посилання. ' : 'Посилання можна надіслати сюди кнопкою «Поділитися» в YouTube, SoundCloud чи Spotify. '}'
                  'Для Spotify Pulse бере назви треків і знаходить їх на YouTube Music. '
                  'Завантажуйте лише те, на що маєте право.',
                  style: TextStyle(color: c.text3, fontSize: 12),
                ),
              ),
            ),
            if (_query.isNotEmpty) SliverToBoxAdapter(child: OnlineSearchView(query: _query)),
            if (d.jobs.isEmpty && _query.isNotEmpty)
              const SliverToBoxAdapter(child: SizedBox(height: 8))
            else if (d.jobs.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.cloud_download_outlined,
                  title: 'Немає завантажень',
                  text: 'Завантажені треки копіюються в бібліотеку,\nа посилання на плейлист створює новий плейлист.',
                ),
              )
            else ...[
              ..._section(
                context,
                title: 'Завантажуються',
                icon: Icons.downloading_rounded,
                // Спершу ті, що качаються, потім черга — у порядку виконання.
                jobs: [
                  ...d.jobs.where((j) => j.isActive && j.status != DownloadStatus.queued),
                  ...d.jobs.where((j) => j.status == DownloadStatus.queued),
                ],
              ),
              ..._section(
                context,
                title: 'Помилки',
                icon: Icons.error_outline_rounded,
                color: c.danger,
                jobs: d.jobs
                    .where((j) => j.status == DownloadStatus.failed || j.status == DownloadStatus.canceled)
                    .toList(),
                actions: [
                  PillButton(label: 'Повторити всі', icon: Icons.refresh_rounded, onTap: d.retryFailed),
                  const SizedBox(width: 8),
                  PillButton(label: 'Прибрати', onTap: d.clearFailed),
                  const SizedBox(width: 8),
                  PillButton(label: 'Журнал', onTap: () => app.nav.go(const LogRoute())),
                ],
              ),
              ..._section(
                context,
                title: 'Завантажено',
                icon: Icons.check_circle_outline_rounded,
                jobs: d.jobs.where((j) => j.status == DownloadStatus.done).toList().reversed.toList(),
                actions: [PillButton(label: 'Очистити', onTap: d.clearDone)],
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _section(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<DownloadJob> jobs,
    Color? color,
    List<Widget> actions = const [],
  }) {
    if (jobs.isEmpty) return const [];
    final c = context.c;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 18, hpad(context) - 8, 6),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 10,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: color ?? c.accent),
                  const SizedBox(width: 8),
                  Text(
                    '$title · ${jobs.length}',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: c.text),
                  ),
                ],
              ),
              // На телефоні кнопки переходять на другий рядок (і прокручуються, якщо шрифт великий).
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: hpad(context) - 8),
        sliver: SliverList.builder(
          itemCount: jobs.length,
          itemBuilder: (context, i) => _JobRow(job: jobs[i]),
        ),
      ),
    ];
  }
}

class _FormatPicker extends StatelessWidget {
  const _FormatPicker({required this.value, required this.onChanged});
  final DownloadFormat value;
  final ValueChanged<DownloadFormat> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return OwnNode(
      child: PopupMenuButton<DownloadFormat>(
        initialValue: value,
        onSelected: onChanged,
        tooltip: 'Формат',
        itemBuilder: (_) => [
          for (final f in DownloadFormat.values) PopupMenuItem(value: f, height: 36, child: Text(f.label)),
        ],
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(8)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value.label, style: TextStyle(fontSize: 13, color: c.text)),
              Icon(Icons.expand_more_rounded, size: 18, color: c.text2),
            ],
          ),
        ),
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({required this.job});
  final DownloadJob job;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        final c = context.c;
        final (label, color) = switch (job.status) {
          DownloadStatus.queued => (job.note ?? 'У черзі', job.note != null ? c.text2 : c.text3),
          DownloadStatus.fetching => (job.note ?? 'Підготовка…', c.text2),
          DownloadStatus.downloading => (
            '${(job.progress * 100).toStringAsFixed(0)}%'
                '${job.speed != null && job.speed != 'NA' ? ' · ${job.speed}' : ''}'
                '${job.eta != null && job.eta != 'NA' ? ' · ${job.eta}' : ''}',
            c.text2,
          ),
          DownloadStatus.converting => ('Конвертація…', c.text2),
          DownloadStatus.importing => ('Додавання в бібліотеку…', c.text2),
          DownloadStatus.done => (job.replaced ? 'Готово (знайдено заміну)' : 'Готово', c.accent),
          DownloadStatus.failed => (job.error ?? 'Помилка', c.danger),
          DownloadStatus.canceled => ('Скасовано', c.text3),
        };
        final song = job.trackId == null ? null : app.library.byId[job.trackId];
        return HoverBox(
          onDoubleTap: song == null ? null : () => app.player.playSongs([song.id]),
          builder: (context, hover) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                song != null
                    ? Cover(song.coverFile, size: 44, radius: 6, seed: song.id)
                    : job.thumbnail != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.network(
                          job.thumbnail!,
                          width: 44,
                          height: 44,
                          cacheHeight: 132,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Cover(null, size: 44, radius: 0, seed: job.title),
                        ),
                      )
                    : Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(6)),
                        child: Icon(Icons.music_note_rounded, color: c.text3, size: 20),
                      ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [if (job.artist?.isNotEmpty ?? false) job.artist!, job.title ?? job.url].join(' — '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.text),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: color),
                      ),
                      if (job.status == DownloadStatus.downloading ||
                          job.status == DownloadStatus.fetching ||
                          job.status == DownloadStatus.converting ||
                          job.status == DownloadStatus.importing) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: job.status == DownloadStatus.downloading ? job.progress : null,
                            minHeight: 3,
                            color: c.accent,
                            backgroundColor: c.surface2,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (song != null)
                  IconBtn(
                    Icons.play_arrow_rounded,
                    tooltip: 'Грати',
                    onTap: () => app.player.playSongs([song.id]),
                  ),
                if (job.status == DownloadStatus.failed || job.status == DownloadStatus.canceled)
                  IconBtn(
                    Icons.refresh_rounded,
                    tooltip: 'Повторити',
                    onTap: () => app.downloader.retry(job),
                  ),
                if (job.isActive)
                  IconBtn(Icons.close_rounded, tooltip: 'Скасувати', onTap: () => app.downloader.cancel(job)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Group {
  _Group(this.playlistId, this.name, this.jobs);
  final int playlistId;
  final String name;
  final List<DownloadJob> jobs;
}

/// Плейлисти, які зараз докачуються.
List<_Group> _playlistGroups(Downloader d) {
  final m = <int, List<DownloadJob>>{};
  for (final j in d.jobs) {
    if (j.playlistId != null) (m[j.playlistId!] ??= []).add(j);
  }
  return [
    for (final e in m.entries)
      if (e.value.any((j) => j.isActive)) _Group(e.key, e.value.first.playlistName ?? 'Плейлист', e.value),
  ];
}

class _PlaylistProgress extends StatelessWidget {
  const _PlaylistProgress({required this.group});
  final _Group group;

  @override
  Widget build(BuildContext context) {
    // Прогрес окремих треків змінюється без сповіщень від Downloader — слухаємо їх напряму.
    return ListenableBuilder(
      listenable: Listenable.merge(group.jobs),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final c = context.c;
    final total = group.jobs.length;
    final done = group.jobs.where((j) => j.status == DownloadStatus.done).length;
    final failed = group.jobs.where((j) => j.status == DownloadStatus.failed).length;
    // Частково завантажені треки теж враховуємо в загальному прогресі.
    final progress =
        group.jobs.fold<double>(
          0,
          (a, j) => a + (j.status == DownloadStatus.done ? 1 : (j.isActive ? j.progress * 0.95 : 0)),
        ) /
        total;
    final compact = isCompact(context);
    final open = PillButton(label: 'Відкрити', onTap: () => app.nav.go(PlaylistRoute(group.playlistId)));
    final cancel = PillButton(
      label: 'Скасувати все',
      onTap: () => app.downloader.cancelPlaylist(group.playlistId),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 4),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Icon(Icons.queue_music_rounded, color: c.accent),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Плейлист «${group.name}»',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$done / $total завантажено${failed > 0 ? ' · помилки: $failed' : ''}',
                    style: TextStyle(fontSize: 12, color: c.text2),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      color: c.accent,
                      backgroundColor: c.surface2,
                    ),
                  ),
                  // Телефон: поруч із кнопками тексту не лишилося б місця.
                  if (compact) ...[
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [open, cancel]),
                  ],
                ],
              ),
            ),
            if (!compact) ...[const SizedBox(width: 12), open, const SizedBox(width: 8), cancel],
          ],
        ),
      ),
    );
  }
}

/// Заміна звуку з відео студійними записами.
class _RestoreCard extends StatelessWidget {
  const _RestoreCard(this.d);
  final Downloader d;

  Future<void> _start(BuildContext context, int n) async {
    final ok = await confirm(
      context,
      title: 'Замінити звук із відео?',
      text:
          'Pulse перевірить ${tracksCount(n)} з YouTube. Для тих, що скачані з кліпів, він знайде студійний '
          'запис із квадратною обкладинкою і замінить ним файл. Старий файл буде видалено.\n\n'
          'Плейлисти, «улюблене» та історія збережуться. Якщо надійного збігу немає, трек лишиться як є.',
      action: 'Замінити',
    );
    if (ok) await d.restoreAudio();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final n = d.clipSongs.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(hpad(context), 4, hpad(context), 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border),
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Студійні версії замість звуку з відео',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    d.restoring
                        ? 'Перевірено ${d.restoreDone} з ${d.restoreTotal}…'
                        : d.restoreInfo ??
                              'Можна перевірити ${tracksCount(n)}: без вступів і з обкладинкою альбому',
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: c.text2),
                  ),
                ],
              ),
            ),
            if (d.restoring)
              PillButton(label: 'Зупинити', icon: Icons.stop_rounded, onTap: d.stopRestore)
            else if (n > 0)
              PillButton(
                label: 'Знайти й замінити',
                icon: Icons.album_rounded,
                onTap: () => _start(context, n),
              ),
          ],
        ),
      ),
    );
  }
}
