import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/platform.dart';
import '../../party/guest_party.dart';
import '../../party/party_set.dart';
import '../../services.dart';
import '../dialogs.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/party_widgets.dart';
import 'big_screen.dart';

enum _Tab { sets, guests, board }

/// Party Mode: DJ-сети, вечірка з гостями та Soundboard.
class PartyPage extends StatefulWidget {
  const PartyPage({super.key});

  @override
  State<PartyPage> createState() => _PartyPageState();
}

class _PartyPageState extends State<PartyPage> {
  _Tab _tab = _Tab.sets;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: Listenable.merge([app.party, app.partyEngine, app.guests]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          PageTitle(
            'Party Mode',
            subtitle: 'Сценарії-сети для діджея, спільна черга для гостей і Soundboard',
            trailing: app.partyEngine.running
                ? PillButton(
                    label: 'Сет грає — Live',
                    icon: Icons.sensors_rounded,
                    primary: true,
                    onTap: () => app.nav.go(const PartyLiveRoute()),
                  )
                : null,
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hpad(context)),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _TabChip('Сети', Icons.view_timeline_rounded, _tab == _Tab.sets, () => setState(() => _tab = _Tab.sets)),
                _TabChip(
                  app.guests.active ? 'Гості · ${app.guests.pending.isNotEmpty ? '${app.guests.pending.length} нових' : 'онлайн'}' : 'Гості',
                  Icons.groups_rounded,
                  _tab == _Tab.guests,
                  () => setState(() => _tab = _Tab.guests),
                ),
                _TabChip('Soundboard', Icons.grid_view_rounded, _tab == _Tab.board, () => setState(() => _tab = _Tab.board)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hpad(context)),
            child: switch (_tab) {
              _Tab.sets => _SetsTab(),
              _Tab.guests => _GuestsTab(),
              _Tab.board => _BoardTab(),
            },
          ),
          if (_tab == _Tab.sets && app.party.sets.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                'Сет — це сценарій вечірки: треки з точками старту й кінця, паузи, утримання до вашої команди,\n'
                'ефекти (airhorn, сирена…) і переходи. Pulse виконує його сам, а ви керуєте з live-екрана.',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.text3, fontSize: 13, height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip(this.label, this.icon, this.selected, this.onTap);
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return HoverBox(
      onTap: onTap,
      radius: 18,
      builder: (_, hover) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? c.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? c.accent : c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: selected ? c.onAccent : c.text2),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? c.onAccent : c.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

// ======================= Сети =======================

class _SetsTab extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables — перебудовується разом зі сторінкою.
  _SetsTab();

  Future<void> _new(BuildContext context) async {
    final name = await promptText(context, title: 'Новий сет', hint: 'Назва (наприклад, «Випускний»)', action: 'Створити');
    if (name == null) return;
    final s = await app.party.create(name);
    app.nav.go(PartySetRoute(s.id));
  }

  /// Сет з плейлиста: треки з crossfade між ними.
  Future<void> _fromPlaylist(BuildContext context) async {
    final lib = app.library;
    if (lib.playlists.isEmpty) {
      toast(context, 'Спершу створіть плейлист');
      return;
    }
    final pl = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Сет з плейлиста'),
        children: [
          for (final p in lib.playlists)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p.id), child: Text(p.name)),
        ],
      ),
    );
    if (pl == null) return;
    final songs = lib.playlistSongs(pl);
    final blocks = <SetBlock>[];
    for (var i = 0; i < songs.length; i++) {
      if (i > 0) blocks.add(SetBlock.transition());
      blocks.add(SetBlock.track(songs[i].fileHash));
    }
    final s = await app.party.create(lib.playlists.firstWhere((p) => p.id == pl).name, blocks: blocks);
    app.nav.go(PartySetRoute(s.id));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final sets = app.party.sets;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            PillButton(label: 'Новий сет', icon: Icons.add_rounded, primary: true, onTap: () => _new(context)),
            PillButton(label: 'З плейлиста', icon: Icons.queue_music_rounded, onTap: () => _fromPlaylist(context)),
          ],
        ),
        const SizedBox(height: 16),
        for (final s in sets) ...[
          _SetCard(set: s),
          const SizedBox(height: 10),
        ],
        if (sets.isEmpty)
          _Card(
            child: Row(
              children: [
                Icon(Icons.view_timeline_rounded, color: c.text3, size: 32),
                const SizedBox(width: 14),
                Expanded(
                  child: Text('Сетів поки немає', style: TextStyle(color: c.text2, fontSize: 14)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SetCard extends StatelessWidget {
  const _SetCard({required this.set});
  final PartySet set;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final eng = app.partyEngine;
    final playing = eng.running && eng.set?.id == set.id;
    final tracks = set.blocks.where((b) => b.kind == BlockKind.track).length;
    return HoverBox(
      onTap: () => app.nav.go(PartySetRoute(set.id)),
      radius: 14,
      onSecondaryTapDown: (d) => _menu(context, d.globalPosition),
      onLongPress: () => _menu(context, null),
      builder: (_, hover) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: playing ? c.accent : c.border),
          color: hover ? null : c.surface,
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, Color.lerp(c.accent, const Color(0xFFFF6B9A), 0.6)!]),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(playing ? Icons.graphic_eq_rounded : Icons.celebration_rounded, color: Colors.white),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(set.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
                  const SizedBox(height: 2),
                  Text(
                    '${set.blocks.length} ${plural(set.blocks.length, 'блок', 'блоки', 'блоків')} · '
                    '${tracksCount(tracks)} · ≈ ${formatLongDuration(Duration(milliseconds: app.party.totalMs(set)))}',
                    style: TextStyle(fontSize: 12.5, color: c.text3),
                  ),
                ],
              ),
            ),
            IconBtn(
              playing ? Icons.sensors_rounded : Icons.play_arrow_rounded,
              tooltip: playing ? 'Live-екран' : 'Запустити сет',
              active: playing,
              onTap: set.blocks.isEmpty
                  ? null
                  : () async {
                      if (!playing) await app.partyEngine.start(set);
                      app.nav.go(const PartyLiveRoute());
                    },
            ),
            IconBtn(Icons.more_horiz_rounded, tooltip: 'Ще', onTap: () => _menu(context, null)),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset? pos) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final at = pos ?? (box == null ? Offset.zero : box.localToGlobal(Offset(box.size.width - 40, 40)));
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: const [
        PopupMenuItem(value: 'edit', height: 36, child: Text('Редагувати')),
        PopupMenuItem(value: 'rename', height: 36, child: Text('Перейменувати…')),
        PopupMenuItem(value: 'dup', height: 36, child: Text('Дублювати')),
        PopupMenuItem(value: 'delete', height: 36, child: Text('Видалити…')),
      ],
    );
    if (!context.mounted) return;
    switch (v) {
      case 'edit':
        app.nav.go(PartySetRoute(set.id));
      case 'rename':
        final n = await promptText(context, title: 'Перейменувати сет', initial: set.name);
        if (n != null) {
          set.name = n;
          await app.party.save(set);
        }
      case 'dup':
        await app.party.duplicate(set);
      case 'delete':
        if (await confirm(context, title: 'Видалити сет?', text: '«${set.name}» буде видалено. Треки лишаться в бібліотеці.')) {
          if (app.partyEngine.set?.id == set.id) await app.partyEngine.stopNow();
          await app.party.delete(set);
        }
    }
  }
}

// ======================= Гості =======================

class _GuestsTab extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _GuestsTab();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final g = app.guests;
    final wide = MediaQuery.sizeOf(context).width > 900;
    final settingsCard = _Card(child: const _GuestSettings());
    if (!g.active) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Спільна черга', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
                const SizedBox(height: 6),
                Text(
                  'Гості в тій самій Wi-Fi сканують QR-код, відкривають сторінку в браузері (нічого встановлювати не треба), '
                  'шукають треки у вашій бібліотеці й замовляють їх — замовлення потрапляють у чергу Pulse.',
                  style: TextStyle(color: c.text2, fontSize: 13.5, height: 1.5),
                ),
                const SizedBox(height: 16),
                PillButton(
                  label: 'Відкрити вечірку',
                  icon: Icons.wifi_tethering_rounded,
                  primary: true,
                  onTap: () async {
                    await g.start();
                    if (isAndroid && context.mounted) toast(context, 'Тримайте Pulse відкритим, поки триває вечірка');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          settingsCard,
        ],
      );
    }
    final qrCard = _Card(
      child: Column(
        children: [
          QrView(g.url ?? '', size: 210),
          const SizedBox(height: 14),
          SelectableText(
            g.url ?? 'Немає мережі',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text),
          ),
          const SizedBox(height: 4),
          Text('Скануйте камерою телефона', style: TextStyle(color: c.text3, fontSize: 12)),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              PillButton(
                label: 'Великий екран',
                icon: Icons.tv_rounded,
                primary: true,
                onTap: () => openBigScreen(context),
              ),
              PillButton(
                label: 'Копіювати',
                icon: Icons.copy_rounded,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: g.url ?? ''));
                  toast(context, 'Адресу скопійовано');
                },
              ),
              PillButton(label: 'Закрити', icon: Icons.stop_circle_outlined, onTap: g.stop),
            ],
          ),
        ],
      ),
    );
    final requests = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          g.hostApproval ? 'Чекають на схвалення (${g.pending.length})' : 'Замовлення',
          trailing: g.hostApproval && g.pending.length > 1
              ? PillButton(label: 'Схвалити всі', icon: Icons.done_all_rounded, onTap: g.approveAll)
              : null,
        ),
        if (g.requests.isEmpty)
          Text('Поки ніхто нічого не замовив. ${g.guests.isEmpty ? '' : 'Гостей онлайн: ${g.guests.length}.'}',
              style: TextStyle(color: c.text3, fontSize: 13)),
        for (final r in g.requests.reversed.take(40)) _RequestRow(r),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 320, child: qrCard),
              const SizedBox(width: 16),
              Expanded(child: settingsCard),
            ],
          )
        else ...[
          qrCard,
          const SizedBox(height: 12),
          settingsCard,
        ],
        requests,
        _BlockedList(),
      ],
    );
  }
}

class _GuestSettings extends StatefulWidget {
  const _GuestSettings();

  @override
  State<_GuestSettings> createState() => _GuestSettingsState();
}

class _GuestSettingsState extends State<_GuestSettings> {
  late final _name = TextEditingController(text: app.settings.partyName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = app.settings;
    Widget sw(String title, String sub, bool v, void Function(bool) on) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: v,
      onChanged: (x) => setState(() => on(x)),
      title: Text(title, style: TextStyle(color: c.text, fontSize: 14)),
      subtitle: Text(sub, style: TextStyle(color: c.text3, fontSize: 12)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Правила вечірки', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 10),
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Назва вечірки (бачать гості)'),
          onChanged: (v) => s.update((x) => x.partyName = v.trim().isEmpty ? 'Вечірка' : v.trim()),
        ),
        const SizedBox(height: 6),
        sw(
          'Режим ведучого',
          'Замовлення потрапляють у чергу лише після вашого схвалення',
          s.partyHostApproval,
          (v) => s.update((x) => x.partyHostApproval = v),
        ),
        sw(
          'Без повторів',
          'Не можна замовити трек, який уже грав протягом 3 годин',
          s.partyNoRepeats,
          (v) => s.update((x) => x.partyNoRepeats = v),
        ),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ліміт на гостя', style: TextStyle(color: c.text, fontSize: 14)),
                  Text(
                    s.partyMaxPerGuest == 0 ? 'Без обмежень' : 'Не більше ${s.partyMaxPerGuest} треків у черзі одночасно',
                    style: TextStyle(color: c.text3, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconBtn(
              Icons.remove_rounded,
              onTap: s.partyMaxPerGuest == 0 ? null : () => setState(() => s.update((x) => x.partyMaxPerGuest--)),
            ),
            SizedBox(
              width: 34,
              child: Text(
                s.partyMaxPerGuest == 0 ? '∞' : '${s.partyMaxPerGuest}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text),
              ),
            ),
            IconBtn(
              Icons.add_rounded,
              onTap: s.partyMaxPerGuest >= 20 ? null : () => setState(() => s.update((x) => x.partyMaxPerGuest++)),
            ),
          ],
        ),
      ],
    );
  }
}

class _RequestRow extends StatelessWidget {
  const _RequestRow(this.r);
  final GuestRequest r;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = app.library.byId[r.songId];
    if (s == null) return const SizedBox.shrink();
    final (label, color) = switch (r.status) {
      RequestStatus.pending => ('чекає', const Color(0xFFFFC65C)),
      RequestStatus.queued => ('у черзі', c.accent),
      RequestStatus.played => ('зіграно', c.text3),
      RequestStatus.rejected => ('відхилено', c.danger),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Cover(s.coverFile, size: 40, seed: s.id),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontSize: 13.5)),
                Text(
                  '${s.artist.isEmpty ? 'Невідомий виконавець' : s.artist} · замовив(ла) ${r.guestName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.text3, fontSize: 12),
                ),
              ],
            ),
          ),
          if (r.status == RequestStatus.pending) ...[
            IconBtn(Icons.close_rounded, tooltip: 'Відхилити', color: c.danger, onTap: () => app.guests.reject(r)),
            IconBtn(Icons.check_rounded, tooltip: 'Схвалити', color: c.accent, onTap: () => app.guests.approve(r)),
          ] else
            Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _BlockedList extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _BlockedList();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final hashes = app.settings.partyBlocked;
    final songs = [for (final h in hashes) ?app.party.song(h)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          'Недоступні для замовлення',
          trailing: PillButton(
            label: 'Додати',
            icon: Icons.block_rounded,
            onTap: () async {
              final picked = await pickSongs(context, title: 'Заборонити для гостей');
              for (final s in picked ?? const []) {
                if (!hashes.contains(s.fileHash)) app.guests.toggleBlocked(s);
              }
            },
          ),
        ),
        if (songs.isEmpty) Text('Гості можуть замовити будь-який трек з бібліотеки.', style: TextStyle(color: c.text3, fontSize: 13)),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in songs)
              InputChip(
                label: Text(s.title),
                onDeleted: () => app.guests.toggleBlocked(s),
                deleteIcon: const Icon(Icons.close_rounded, size: 16),
              ),
          ],
        ),
      ],
    );
  }
}

// ======================= Soundboard =======================

class _BoardTab extends StatelessWidget {
  // ignore: prefer_const_constructors_in_immutables
  _BoardTab();

  Future<void> _addSound(BuildContext context) async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Аудіо', extensions: ['mp3', 'wav', 'ogg', 'opus', 'm4a', 'flac', 'aac']),
      ],
    );
    for (final f in files) {
      await app.party.addSound(f.path);
    }
    if (files.isNotEmpty && context.mounted) toast(context, 'Додано: ${files.length}');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = app.party;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Пади працюють на live-екрані: клавіші F1–F12 (перші дев\'ять — ще й 1–9). Натисніть пад, щоб прослухати, '
          'або «⋯», щоб призначити інший звук.',
          style: TextStyle(color: c.text2, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 14),
        const SoundPads(editable: true),
        _SectionTitle(
          'Звуки',
          trailing: PillButton(label: 'Додати свій звук', icon: Icons.upload_file_rounded, onTap: () => _addSound(context)),
        ),
        for (final s in store.sounds)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                IconBtn(Icons.play_arrow_rounded, tooltip: 'Прослухати', onTap: () => app.partyEngine.playSound(s.id)),
                const SizedBox(width: 6),
                Icon(s.builtIn ? Icons.graphic_eq_rounded : Icons.mic_rounded, size: 16, color: c.text3),
                const SizedBox(width: 10),
                Expanded(child: Text(s.name, style: TextStyle(color: c.text, fontSize: 14))),
                if (s.durationMs > 0) Text(formatMs(s.durationMs), style: TextStyle(color: c.text3, fontSize: 12)),
                if (!s.builtIn) ...[
                  IconBtn(Icons.edit_rounded, size: 17, tooltip: 'Перейменувати', onTap: () async {
                    final n = await promptText(context, title: 'Назва звуку', initial: s.name);
                    if (n != null) await store.renameSound(s, n);
                  }),
                  IconBtn(Icons.delete_outline_rounded, size: 18, tooltip: 'Видалити', onTap: () => store.deleteSound(s)),
                ] else
                  const SizedBox(width: 68),
              ],
            ),
          ),
      ],
    );
  }
}

/// Сітка падів Soundboard (також на live-екрані).
class SoundPads extends StatelessWidget {
  const SoundPads({super.key, this.editable = false, this.compact = false});
  final bool editable;
  final bool compact;

  static String keyLabel(int i) => i < 9 ? 'F${i + 1} · ${i + 1}' : 'F${i + 1}';

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: app.party,
      builder: (context, _) {
        final pads = app.party.pads;
        return LayoutBuilder(
          builder: (context, box) {
            final cols = box.maxWidth > 700 ? 6 : (box.maxWidth > 420 ? 4 : 3);
            return GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: compact ? 1.9 : 1.5,
              children: [
                for (var i = 0; i < 12; i++)
                  _Pad(
                    index: i,
                    soundId: i < pads.length && pads[i].isNotEmpty ? pads[i] : null,
                    editable: editable,
                    color: HSLColor.fromAHSL(1, (i * 30.0) % 360, 0.55, 0.55).toColor(),
                    c: c,
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Pad extends StatefulWidget {
  const _Pad({required this.index, required this.soundId, required this.editable, required this.color, required this.c});
  final int index;
  final String? soundId;
  final bool editable;
  final Color color;
  final AppColors c;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  bool _down = false;

  Future<void> _assign() async {
    final s = await pickSound(context, title: 'Пад ${SoundPads.keyLabel(widget.index)}');
    if (s != null) await app.party.setPad(widget.index, s.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final snd = app.party.sound(widget.soundId);
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: snd == null ? (widget.editable ? _assign : null) : () => app.partyEngine.playSound(snd.id),
      onSecondaryTap: widget.editable ? _assign : null,
      onLongPress: widget.editable ? _assign : null,
      child: AnimatedScale(
        scale: _down ? 0.94 : 1,
        duration: const Duration(milliseconds: 80),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: snd == null ? c.surface : widget.color.withValues(alpha: _down ? 0.55 : 0.25),
            border: Border.all(color: snd == null ? c.border : widget.color.withValues(alpha: 0.8)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: Text(
                  snd?.name ?? (widget.editable ? '+ звук' : ''),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: snd == null ? c.text3 : c.text,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                child: Text(SoundPads.keyLabel(widget.index), style: TextStyle(color: c.text3, fontSize: 10)),
              ),
              if (widget.editable && snd != null)
                Positioned(
                  right: -6,
                  top: -6,
                  child: IconBtn(Icons.more_horiz_rounded, size: 16, box: 26, onTap: _assign),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
