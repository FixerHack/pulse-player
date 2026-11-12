import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/paths.dart';
import '../../core/platform.dart';
import '../../services.dart';
import '../../sync/pulse_archive.dart';
import '../../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Синхронізація між пристроями по Wi-Fi та архів Pulse.
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  List<RemoteDevice>? _found;
  bool _searching = false;

  // Стан архіву (експорт/імпорт ідуть тут, а не в SyncService).
  String? _archiveStatus;
  double? _archiveProgress;

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _found = null;
    });
    final list = await app.sync.discover();
    if (!mounted) return;
    setState(() {
      _found = list;
      _searching = false;
    });
  }

  Future<void> _connect(RemoteDevice d) async {
    final code = await _askCode(d.name);
    if (code == null) return;
    await app.sync.syncWith(d, code);
  }

  Future<String?> _askCode(String name) {
    final ctl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Код з «$name»'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w700),
          textAlign: TextAlign.center,
          decoration: const InputDecoration(hintText: '••••••', counterText: ''),
          onSubmitted: (v) => v.length == 6 ? Navigator.pop(ctx, v) : null,
        ),
        actions: [
          PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx)),
          PillButton(
            label: 'Синхронізувати',
            primary: true,
            onTap: () => ctl.text.length == 6 ? Navigator.pop(ctx, ctl.text) : null,
          ),
        ],
      ),
    );
  }

  Future<void> _manual() async {
    final ctl = TextEditingController();
    final addr = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Адреса пристрою'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '192.168.0.12:51234'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          PillButton(label: 'Скасувати', onTap: () => Navigator.pop(ctx)),
          PillButton(label: 'Підключитися', primary: true, onTap: () => Navigator.pop(ctx, ctl.text)),
        ],
      ),
    );
    if (addr == null) return;
    final m = RegExp(r'^\s*([\d.]+):(\d+)\s*$').firstMatch(addr);
    if (m == null) {
      if (mounted) toast(context, 'Формат адреси: 192.168.0.12:51234');
      return;
    }
    final d = await app.sync.probe(m.group(1)!, int.parse(m.group(2)!));
    if (!mounted) return;
    if (d == null) {
      toast(context, 'За цією адресою Pulse не відповідає');
      return;
    }
    await _connect(d);
  }

  // ---------------- Архів ----------------

  Future<void> _export() async {
    final withSongs = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Архів Pulse'),
        content: Text(
          'Архів з музикою можна відкрити на будь-якому пристрої з Pulse — усе з\'явиться як тут.\n'
          'Без музики він маленький: лише плейлисти, «улюблені», статистика й налаштування.',
          style: TextStyle(color: ctx.c.text2, fontSize: 13, height: 1.4),
        ),
        actions: [
          PillButton(label: 'Без музики', onTap: () => Navigator.pop(ctx, false)),
          PillButton(label: 'З музикою', primary: true, onTap: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (withSongs == null || !mounted) return;
    final name = PulseArchive.suggestedName();
    String? target;
    if (isAndroid) {
      target = p.join(AppPaths.temp.path, name);
    } else {
      final loc = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Архів Pulse', extensions: ['pulse']),
        ],
      );
      target = loc?.path;
    }
    if (target == null) return;
    setState(() {
      _archiveStatus = 'Створення архіву…';
      _archiveProgress = null;
    });
    try {
      await PulseArchive.export(app.exchange, target, withSongs: withSongs);
      var where = target;
      if (isAndroid) {
        where = await PulseArchive.saveToDownloads(target, name);
        await File(target).delete();
      }
      if (mounted) toast(context, 'Архів збережено: $where');
    } catch (e) {
      if (mounted) toast(context, 'Не вдалося створити архів: $e');
    } finally {
      if (mounted) setState(() => _archiveStatus = null);
    }
  }

  Future<void> _import() async {
    final f = await openFile(
      acceptedTypeGroups: isAndroid
          ? const []
          : const [
              XTypeGroup(label: 'Архів Pulse', extensions: ['pulse', 'zip']),
            ],
    );
    if (f == null || !mounted) return;
    final applySettings = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Імпорт архіву'),
        content: Text(
          'Музика й плейлисти з архіву додадуться до вашої бібліотеки — нічого не видалиться.\n'
          'Перенести також налаштування (тема, еквалайзер, звук)?',
          style: TextStyle(color: ctx.c.text2, fontSize: 13, height: 1.4),
        ),
        actions: [
          PillButton(label: 'Лише музику', onTap: () => Navigator.pop(ctx, false)),
          PillButton(label: 'Разом з налаштуваннями', primary: true, onTap: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (applySettings == null) return;
    setState(() => _archiveStatus = 'Імпорт…');
    try {
      final stats = await PulseArchive.import(
        app.exchange,
        f.path,
        applySettings: applySettings,
        progress: (stage, done, total) {
          if (!mounted) return;
          setState(() {
            _archiveStatus = 'Імпорт: $stage ($done/$total)';
            _archiveProgress = total == 0 ? null : done / total;
          });
        },
      );
      if (mounted) toast(context, 'Імпортовано — $stats');
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Не вдалося імпортувати: $e');
    } finally {
      if (mounted) setState(() => _archiveStatus = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.sync,
      builder: (context, _) {
        final c = context.c;
        final s = app.sync;
        Widget card(List<Widget> children) => Padding(
          padding: EdgeInsets.fromLTRB(hpad(context), 8, hpad(context), 8),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
          ),
        );
        Widget heading(IconData icon, String title, String sub, [Widget? trailing]) => Row(
          children: [
            Icon(icon, color: c.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text),
                  ),
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(fontSize: 12.5, color: c.text2, height: 1.35)),
                ],
              ),
            ),
            ?trailing,
          ],
        );

        return ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const PageTitle(
              'Синхронізація',
              subtitle: 'Комп\'ютер ↔ телефон в одній Wi-Fi мережі, без хмари',
            ),
            if (s.status != null || s.lastResult != null)
              card([
                if (s.status != null) ...[
                  Text(
                    s.status!,
                    style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: s.progress, color: c.accent, minHeight: 4),
                ] else
                  Text(s.lastResult!, style: TextStyle(color: c.text)),
              ]),
            card([
              heading(
                Icons.wifi_tethering_rounded,
                'Приймати підключення',
                'Увімкніть на одному пристрої — і підключіться до нього з іншого',
                Switch(
                  value: s.serving,
                  onChanged: (v) => v ? app.sync.startServer() : app.sync.stopServer(),
                ),
              ),
              if (s.serving) ...[
                const SizedBox(height: 18),
                Center(
                  child: Column(
                    children: [
                      Text('Код для підключення', style: TextStyle(fontSize: 12, color: c.text2)),
                      const SizedBox(height: 4),
                      SelectableText(
                        s.code,
                        style: TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 10,
                          color: c.accent,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '«${s.deviceName}» · ${s.addresses.map((a) => '$a:${s.port}').join('  ·  ')}',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: c.text3),
                      ),
                      if (!isAndroid) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Якщо Windows запитає дозвіл для Pulse у мережі — дозвольте для приватних мереж.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: c.text3),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ]),
            card([
              heading(
                Icons.devices_rounded,
                'Підключитися до іншого пристрою',
                'На іншому пристрої має бути увімкнено «Приймати підключення»',
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PillButton(
                    label: _searching ? 'Шукаю…' : 'Знайти пристрої',
                    icon: Icons.search_rounded,
                    primary: true,
                    onTap: _searching || s.busy ? null : _search,
                  ),
                  PillButton(label: 'Ввести адресу', onTap: s.busy ? null : _manual),
                ],
              ),
              if (_found != null) ...[
                const SizedBox(height: 12),
                if (_found!.isEmpty)
                  Text(
                    'Нікого не знайдено. Перевірте, що пристрої в одній Wi-Fi мережі і на іншому увімкнено '
                    '«Приймати підключення», або введіть адресу вручну.',
                    style: TextStyle(fontSize: 12.5, color: c.text2, height: 1.4),
                  )
                else
                  for (final d in _found!)
                    HoverBox(
                      onTap: s.busy ? null : () => _connect(d),
                      builder: (_, _) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                        child: Row(
                          children: [
                            Icon(
                              d.platform == 'android' ? Icons.smartphone_rounded : Icons.computer_rounded,
                              color: c.text2,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    d.name,
                                    style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
                                  ),
                                  Text(
                                    '${d.host} · ${d.tracks} треків',
                                    style: TextStyle(fontSize: 12, color: c.text2),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.sync_rounded, color: c.accent),
                          ],
                        ),
                      ),
                    ),
              ],
            ]),
            card([
              heading(
                Icons.inventory_2_outlined,
                'Архів Pulse',
                'Один файл .pulse з музикою, плейлистами, статистикою й налаштуваннями. '
                    'Відкривається на будь-якому пристрої з Pulse і додається до бібліотеки, нічого не видаляючи.',
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PillButton(
                    label: 'Створити архів',
                    icon: Icons.archive_outlined,
                    onTap: _archiveStatus != null ? null : _export,
                  ),
                  PillButton(
                    label: 'Імпортувати архів',
                    icon: Icons.unarchive_outlined,
                    onTap: _archiveStatus != null ? null : _import,
                  ),
                ],
              ),
              if (_archiveStatus != null) ...[
                const SizedBox(height: 12),
                Text(_archiveStatus!, style: TextStyle(fontSize: 12.5, color: c.text2)),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _archiveProgress, color: c.accent, minHeight: 3),
              ],
            ]),
          ],
        );
      },
    );
  }
}
